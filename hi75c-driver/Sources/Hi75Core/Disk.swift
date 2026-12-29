import Foundation

/// The one way this package reads files, so that a test can count what a poll reads. `DiskReadTests`
/// goes red when somebody reads a file past it.
package enum Disk {
    package enum Look: Equatable, Sendable { case file, folder, stamp }

    /// For tests only. Told of every look, before it.
    package static var observer: (@Sendable (Look, URL) -> Void)? {
        get { lock.withLock { told } }
        set { lock.withLock { told = newValue } }
    }
    private static let lock = NSLock()
    /// Touched only under `lock`.
    nonisolated(unsafe) private static var told: (@Sendable (Look, URL) -> Void)?

    package static func data(at url: URL) throws -> Data {
        tell(.file, url)
        return try Data(contentsOf: url)
    }

    static func names(in folder: URL) throws -> [String] {
        tell(.folder, folder)
        return try FileManager.default.contentsOfDirectory(atPath: folder.path)
    }

    /// Opens nothing.
    static func stamp(of url: URL) -> FileStamp? {
        tell(.stamp, url)
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return FileStamp(
            device: info.st_dev, inode: info.st_ino, links: UInt64(info.st_nlink), size: info.st_size,
            changed: [info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec, info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec])
    }

    private static func tell(_ look: Look, _ url: URL) { observer?(look, url) }
}

/// Which file or folder it is and when it was last changed. The change time is in it because it cannot be
/// set back, as a copy from a backup does with the modification time. That of a folder moves when an
/// entry is added, removed, renamed or replaced, and not when something inside an entry changes.
struct FileStamp: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let links: UInt64
    let size: off_t
    let changed: [Int]
}

/// What was read from one file, until the file is another or was changed, also in place. For showing
/// only: what decides about a write reads the file itself. Touch it only while the device lock is held.
final class Remembered<Value> {
    private var held: (stamp: FileStamp?, value: Value)?

    func value(of file: URL, read: () -> Value) -> Value {
        let stamp = Disk.stamp(of: file) // before reading, so that a change meanwhile is seen next time
        if let held, held.stamp == stamp { return held.value }
        let value = read()
        held = (stamp, value)
        return value
    }
}

/// The backups as `Backup.list` gives them, without reading them all again while nothing was added or
/// removed. For showing only, like `Remembered`: whoever restores, deletes or relies on a backup reads
/// it from the disk.
///
/// Read again, all of them, when the folder has changed or this process has written or deleted one.
/// Backups that are not complete are looked at every time, so one that is being written, or is repaired in
/// place, is seen. One that is damaged in place after it was read counts until the folder changes.
final class BackupLook: @unchecked Sendable { // everything is touched only under `lock`
    private struct Key: Equatable {
        let folder: FileStamp?
        let generation: Int
    }

    private let supportDirectory: URL
    private var root: URL { Backup.root(in: supportDirectory) }
    private let stamp: (URL) -> FileStamp?
    private let lock = NSLock()
    private var key: Key?
    private var entries: [Backup.Entry] = []
    private var incomplete: [String] = []
    // Only good answers are kept; one that is not may be put right without a trace in the folder.
    private var newestSound: Backup.Entry?
    private var wayBack: (key: Key, note: FileStamp?)?

    /// `stamp` is replaced only by tests.
    init(supportDirectory: URL, stamp: @escaping (URL) -> FileStamp? = Disk.stamp) {
        self.supportDirectory = supportDirectory
        self.stamp = stamp
    }

    /// The same as `Backup.list(root:).count`.
    var count: Int { lock.withLock { current().count } }

    /// The newest sound backup of settings the user had.
    var newest: Backup.Entry? {
        lock.withLock {
            let entries = current()
            if newestSound == nil { newestSound = entries.first { !$0.meta.isOfSelfTest && Backup.isSound($0, root: root) } }
            return newestSound
        }
    }

    /// What `Backup.isWayBack` says.
    var hasWayBack: Bool {
        lock.withLock {
            let entries = current()
            guard let key else { return false }
            let note = stamp(OriginalBackup.url(in: supportDirectory))
            if let wayBack, wayBack.key == key, wayBack.note == note { return true }
            let answer = Backup.isWayBack(among: entries, in: supportDirectory)
            wayBack = answer ? (key, note) : nil
            return answer
        }
    }

    private func current() -> [Backup.Entry] {
        // Taken before reading, so that a change meanwhile is seen next time.
        let now = Key(folder: stamp(root), generation: Backup.generation)
        if key != now {
            (key, entries, incomplete, newestSound) = (nil, [], [], nil)
            if now.folder != nil {
                guard let names = try? Disk.names(in: root) else { return [] }
                incomplete = names
            }
            key = now
        }
        guard !incomplete.isEmpty else { return entries }
        let found = incomplete.compactMap { try? Backup.entry(id: $0, root: root) }
        guard !found.isEmpty else { return entries }
        incomplete.removeAll { Set(found.map(\.id)).contains($0) }
        entries = (entries + found).sorted(by: Backup.isNewer)
        newestSound = nil
        return entries
    }
}
