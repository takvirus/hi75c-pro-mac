import Foundation

/// Which backups may be deleted. Decides only; `BackupKeeper` deletes.
enum BackupRule {
    /// How many of the automatic backups, those made before a write, are kept: the newest.
    static let automaticLimit = 100

    /// The ids of the backups that are no longer kept. Never the original, never one made by hand, never
    /// one of `spared`, and nothing that is not certainly automatic.
    static func surplus(of entries: [Backup.Entry], original: String, sparing spared: Set<String>) -> Set<String> {
        let automatic = entries.filter(\.meta.isAutomatic).sorted(by: Backup.isNewer)
        return Set(automatic.dropFirst(automaticLimit).map(\.id)).subtracting(spared).subtracting([original])
    }
}

/// The first backup: what the keyboard held before this tool first wrote to it. Which one that is gets
/// noted once, in a file that is never replaced, whatever happens to the backups.
enum OriginalBackup {
    struct Note: Codable, Equatable {
        let id: String
        let createdAt: String
        /// Of `meta.json`, which holds the checksums of the other files.
        let metaSHA256: String
    }

    enum State: Equatable {
        /// There is no backup it could be yet.
        case none
        case saved(Note)
        case missing(Note)
        /// The backup, or without a note the file that says which one it is, cannot be used.
        case damaged(Note?)
    }

    static func url(in supportDirectory: URL) -> URL {
        supportDirectory.appendingPathComponent("original-backup.json")
    }

    /// Changes nothing. Without a note: the backup that would be noted.
    static func state(among entries: [Backup.Entry], in supportDirectory: URL) -> State {
        let root = Backup.root(in: supportDirectory)
        let file = url(in: supportDirectory)
        guard FileManager.default.fileExists(atPath: file.path) else {
            return candidate(among: entries, root: root).map(State.saved) ?? .none
        }
        guard let data = try? Data(contentsOf: file), let note = try? JSONDecoder().decode(Note.self, from: data) else {
            return .damaged(nil)
        }
        do {
            let entry = try Backup.entry(id: note.id, root: root)
            return Backup.isSound(entry, root: root) && Self.note(on: entry, root: root) == note ? .saved(note) : .damaged(note)
        } catch Hi75Error.backupNotFound { return .missing(note) } catch { return .damaged(note) }
    }

    /// Notes which backup is the original, unless that was done before or there is none yet.
    static func keep(among entries: [Backup.Entry], in supportDirectory: URL) throws {
        let target = url(in: supportDirectory)
        guard !FileManager.default.fileExists(atPath: target.path),
            let note = candidate(among: entries, root: Backup.root(in: supportDirectory))
        else { return }
        try Storage.perform {
            // Moved into place whole: moving fails when the target exists.
            let draft = supportDirectory.appendingPathComponent("original-backup-\(UUID().uuidString).tmp")
            defer { try? FileManager.default.removeItem(at: draft) }
            try Storage.writeJSON(note, to: draft)
            try FileManager.default.moveItem(at: draft, to: target)
        }
    }

    private static func candidate(among entries: [Backup.Entry], root: URL) -> Note? {
        entries.sorted(by: Backup.isNewer).last { !$0.meta.isOfSelfTest && Backup.isSound($0, root: root) }
            .flatMap { note(on: $0, root: root) }
    }

    private static func note(on entry: Backup.Entry, root: URL) -> Note? {
        let meta = root.appendingPathComponent(entry.id).appendingPathComponent("meta.json")
        return (try? Data(contentsOf: meta)).map {
            Note(id: entry.id, createdAt: entry.meta.timestamp, metaSHA256: Hex.sha256($0))
        }
    }
}

/// Looks after the backups in the support folder: notes the original and deletes old automatic ones.
/// Use it only while the device lock is held; whoever makes a backup holds it too. It knows no other
/// folder, so one chosen with `probe --backup-dir` is never touched.
struct BackupKeeper {
    let supportDirectory: URL
    /// An unattended check leaves no trace: nothing is noted and nothing deleted.
    let isCheck: Bool

    private var root: URL { Backup.root(in: supportDirectory) }

    /// The original, which is noted now if it was not before.
    func original(among entries: [Backup.Entry]) -> OriginalBackup.State {
        if !isCheck { try? OriginalBackup.keep(among: entries, in: supportDirectory) }
        return OriginalBackup.state(among: entries, in: supportDirectory)
    }

    /// Runs `work`, which writes to the keyboard, and cleans up when it is over, well or badly. What it
    /// returns or throws is passed on as it is, and trouble with cleaning up is nobody's problem.
    func cleaningUp<T>(after work: () throws -> T) throws -> T {
        let before = names()
        defer {
            // The backups of this very work, one of which an error message may name.
            let made = names().subtracting(before)
            if !isCheck { try? cleanUp(sparing: made) }
        }
        return try work()
    }

    private func names() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
    }

    private func cleanUp(sparing made: Set<String>) throws {
        // With a link in its place, the backups would be somewhere else.
        let type = try FileManager.default.attributesOfItem(atPath: root.path)[.type] as? FileAttributeType
        guard type == .typeDirectory else { return }
        let entries = try Backup.entries(root: root)
        // Every write makes a backup first. Without a finished one, nothing was written.
        guard entries.contains(where: { made.contains($0.id) }) else { return }
        try OriginalBackup.keep(among: entries, in: supportDirectory)
        // A damaged original may be needed no less: until it is back, everything stays.
        guard case .saved(let original) = OriginalBackup.state(among: entries, in: supportDirectory) else { return }
        // Damaged ones neither count nor go.
        let sound = entries.filter { Backup.isSound($0, root: root) }
        let surplus = BackupRule.surplus(of: sound, original: original.id, sparing: made)
        for entry in sound.reversed() where surplus.contains(entry.id) && Backup.holdsNothingElse(entry, root: root) {
            // The one place where a backup is deleted; see `SafetyTests`. One that resists stops no other.
            try? FileManager.default.removeItem(at: root.appendingPathComponent(entry.id, isDirectory: true))
        }
    }
}
