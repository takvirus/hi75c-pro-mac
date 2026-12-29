import Foundation

enum Storage {
    static func fileStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    static func isoStamp(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    /// `directory/name`, or `name-2`, `name-3`… so an earlier file is never overwritten.
    static func freshURL(in directory: URL, name: String, suffix: String = "") -> URL {
        var url = directory.appendingPathComponent(name + suffix)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(name)-\(n)\(suffix)")
            n += 1
        }
        return url
    }

    static func writeJSON(
        _ value: some Encodable, to url: URL, options: Data.WritingOptions = .withoutOverwriting
    ) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(value).write(to: url, options: options)
    }

    /// Reports any file-system failure as a `Hi75Error`.
    static func perform<T>(_ work: () throws -> T) throws -> T {
        do { return try work() } catch let error as Hi75Error { throw error } catch {
            throw Hi75Error.file(LocalizedText(describing: error))
        }
    }
}

struct BackupMeta: Codable, Equatable {
    struct File: Codable, Equatable {
        let bytes: Int
        let sha256: String
    }

    let modelID: String
    let timestamp: String
    let toolVersion: String
    /// A `BackupReason`. Missing in backups made before version 0.8.0. Kept as a string, so that a
    /// reason from a later version does not make the backup unreadable.
    let reasonCode: String?
    /// The reason in Vietnamese: all there is in backups made before version 0.8.0, and what those
    /// versions show. Missing in backups made by version 0.1.0, which only `probe` could make.
    let reason: String?
    /// True when the block is one the self-test wrote, not one the user had. Missing, and so not
    /// true, in backups made before version 0.3.0.
    let selfTestState: Bool?
    let files: [String: File]

    private var knownReason: BackupReason? {
        reasonCode.flatMap(BackupReason.init(rawValue:)) ?? reason.flatMap(BackupReason.init(stored:))
    }

    /// The reason to show. A sentence nobody here knows is shown as it was stored.
    var reasonText: LocalizedText {
        knownReason?.text ?? reason.map(LocalizedText.init(verbatim:)) ?? BackupReason.manual.text
    }

    /// Only a person could make a backup without any reason; see `reason`.
    var isMadeByHand: Bool { knownReason == .manual || reasonCode == nil && reason == nil }

    /// Made by this tool before a write. False when in doubt, as for a reason of a later version:
    /// only what is certainly automatic may ever be deleted.
    var isAutomatic: Bool {
        if let reasonCode, BackupReason(rawValue: reasonCode) == nil { return false }
        return knownReason?.isAutomatic ?? false
    }

    /// Holds a block of the self-test's making, not one the user had.
    var isOfSelfTest: Bool { selfTestState == true || knownReason == .selfTestState }
}

/// Why a backup was made. The raw values are stored in backups; never rename one.
enum BackupReason: String, CaseIterable {
    case manual
    case beforeLighting = "before_lighting"
    case beforeSleepTimer = "before_sleep_timer"
    case beforeKnobMode = "before_knob_mode"
    case beforeSelfTest = "before_self_test"
    case beforeRestore = "before_restore"
    case selfTestState = "self_test_state"
    case beforePalette = "before_palette"
    case beforePaletteRestore = "before_palette_restore"

    var text: LocalizedText { Strings.backupReason(self) }

    /// Whether this tool makes such a backup by itself, before a write. Those are deleted in time, see
    /// `BackupRule`; the others are kept forever. No `default`: a new reason has to say which it is.
    var isAutomatic: Bool {
        switch self {
        case .manual: return false
        case .beforeLighting, .beforeSleepTimer, .beforeKnobMode, .beforeSelfTest, .beforeRestore, .selfTestState,
            .beforePalette, .beforePaletteRestore:
            return true
        }
    }

    /// Recognizes the sentence that versions before 0.8.0 stored instead of a code.
    init?(stored sentence: String) {
        guard let known = Self.allCases.first(where: { $0.text.vi == sentence }) else { return nil }
        self = known
    }
}

/// What a backup says about itself.
struct BackupLabel: Equatable {
    let reason: BackupReason
    var isSelfTestState = false

    /// For the backups taken while the self-test puts the initial block back.
    static let selfTestState = BackupLabel(reason: .selfTestState, isSelfTestState: true)
}

enum Backup {
    /// Goes up whenever this process has written or deleted a backup, see `BackupLook`.
    static var generation: Int { changes.withLock { changeCount } }
    private static let changes = NSLock()
    /// Touched only under `changes`.
    nonisolated(unsafe) private static var changeCount = 0

    static func noteChange() { changes.withLock { changeCount += 1 } }

    static func root(in supportDirectory: URL) -> URL {
        supportDirectory.appendingPathComponent("backups", isDirectory: true)
    }

    /// When a backup was last added or removed; nil when there has never been one.
    static func lastChange(in root: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: root.path)[.modificationDate] as? Date
    }

    /// The folder the user named: one that exists, or one that can be created inside `home`.
    static func customRoot(_ path: String, home: URL) throws -> URL {
        let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else { throw Hi75Error.usage(Strings.notAFolder(path)) }
            return url
        }
        // Follow links in the part that exists, so a link inside `home` cannot lead out of it.
        var existing = url.deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: existing.path) { existing.deleteLastPathComponent() }
        let inside = existing.resolvingSymlinksInPath().pathComponents
        guard inside.starts(with: home.resolvingSymlinksInPath().pathComponents) else {
            throw Hi75Error.usage(Strings.folderOutsideHome(path))
        }
        return url
    }

    /// Writes a new timestamped folder under `root` and returns it.
    static func write(
        modelID: UInt8, config: ConfigBlock, palette: [UInt8]?, label: BackupLabel, root: URL, date: Date
    ) throws -> URL {
        defer { noteChange() }
        return try Storage.perform {
            let folder = Storage.freshURL(in: root, name: Storage.fileStamp(date))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var files: [String: BackupMeta.File] = [:]
            for (name, bytes) in [("config.bin", config.bytes), ("palette.bin", palette)] {
                guard let bytes else { continue }
                let url = folder.appendingPathComponent(name)
                try Data(bytes).write(to: url, options: .withoutOverwriting)
                let stored = try Disk.data(at: url)
                guard stored == Data(bytes) else {
                    throw Hi75Error.file(Strings.readBackDiffers(name))
                }
                files[name] = .init(bytes: stored.count, sha256: Hex.sha256(stored))
            }
            // Written last: a folder without meta.json is an incomplete backup.
            try Storage.writeJSON(
                BackupMeta(
                    modelID: Hex.byte(modelID), timestamp: Storage.isoStamp(date),
                    toolVersion: ToolInfo.version, reasonCode: label.reason.rawValue, reason: label.reason.text.vi,
                    selfTestState: label.isSelfTestState, files: files),
                to: folder.appendingPathComponent("meta.json"))
            return folder
        }
    }

    struct Entry: Equatable {
        let id: String
        let meta: BackupMeta
        let config: ConfigBlock
    }

    /// Complete backups under `root`, newest first. Incomplete folders are left out.
    static func list(root: URL) -> [Entry] { (try? entries(root: root)) ?? [] }

    /// The same list, but a folder that cannot be read is an error and not an empty list.
    static func entries(root: URL) throws -> [Entry] {
        try Storage.perform { try Disk.names(in: root) }
            .compactMap { try? entry(id: $0, root: root) }.sorted(by: isNewer)
    }

    /// Any two backups are in one order, however they are listed.
    static func isNewer(_ one: Entry, than other: Entry) -> Bool {
        if one.meta.timestamp != other.meta.timestamp { return one.meta.timestamp > other.meta.timestamp }
        let order = one.id.compare(other.id, options: .numeric)
        return order == .orderedSame ? one.id > other.id : order == .orderedDescending
    }

    /// Everything the backup says it holds is there and undamaged, and could be restored.
    static func isSound(_ entry: Entry, root: URL) -> Bool {
        guard (try? Date(entry.meta.timestamp, strategy: .iso8601)) != nil,
            (try? load(id: entry.id, root: root)) != nil
        else { return false }
        return entry.meta.files["palette.bin"] == nil || (try? loadPalette(id: entry.id, root: root)) != nil
    }

    /// The cable could put things right: the original backup is there and undamaged, and so is one the
    /// user had. Changes nothing.
    static func isWayBack(among entries: [Entry], in supportDirectory: URL) -> Bool {
        let root = root(in: supportDirectory)
        guard case .saved = OriginalBackup.state(among: entries, in: supportDirectory) else { return false }
        return entries.contains { !$0.meta.isOfSelfTest && isSound($0, root: root) }
    }

    /// The folder of the backup holds the files that make it up, and nothing else: no file of somebody
    /// else's, no folder and no link.
    static func holdsNothingElse(_ entry: Entry, root: URL) -> Bool {
        let folder = root.appendingPathComponent(entry.id, isDirectory: true)
        let expected = Set(entry.meta.files.keys).union(["meta.json"])
        guard expected.isSubset(of: ["config.bin", "palette.bin", "meta.json"]),
            let names = try? Disk.names(in: folder), Set(names) == expected
        else { return false }
        return names.allSatisfy {
            let path = folder.appendingPathComponent($0).path
            return (try? FileManager.default.attributesOfItem(atPath: path)[.type]) as? FileAttributeType == .typeRegular
        }
    }

    /// The block to restore, or an error if anything about the backup is off.
    static func load(id: String, root: URL) throws -> ValidatedConfig {
        let entry = try entry(id: id, root: root)
        guard entry.meta.modelID == Hex.byte(Session.supportedModel) else {
            throw Hi75Error.backupInvalid(Strings.backupOfOtherModel(entry.meta.modelID))
        }
        guard entry.meta.files["config.bin"]?.sha256 == Hex.sha256(entry.config.bytes) else {
            throw Hi75Error.backupInvalid(Strings.checksumDiffers("config.bin"))
        }
        guard let config = ValidatedConfig(entry.config) else {
            throw Hi75Error.backupInvalid(Strings.backupBadTrailer)
        }
        return config
    }

    /// The palette of a backup that has one.
    static func loadPalette(id: String, root: URL) throws -> SavedPalette {
        _ = try load(id: id, root: root) // the same checks as for the config, which comes first
        let meta = try entry(id: id, root: root).meta
        guard let file = meta.files["palette.bin"] else {
            throw Hi75Error.backupInvalid(Strings.backupWithoutPalette)
        }
        guard let data = try? Disk.data(at: root.appendingPathComponent(id).appendingPathComponent("palette.bin")),
            file.sha256 == Hex.sha256(data)
        else { throw Hi75Error.backupInvalid(Strings.checksumDiffers("palette.bin")) }
        return try SavedPalette(Array(data))
    }

    static func entry(id: String, root: URL) throws -> Entry {
        // An id is a bare folder name: nothing that could lead outside `root`.
        guard id.range(of: #"\A[A-Za-z0-9_-]+\z"#, options: .regularExpression) != nil else {
            throw Hi75Error.backupInvalid(Strings.backupBadName(id))
        }
        let folder = root.appendingPathComponent(id, isDirectory: true)
        let type = try? FileManager.default.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType
        guard type == .typeDirectory else { throw Hi75Error.backupNotFound(id) } // a symlink is refused too
        guard let json = try? Disk.data(at: folder.appendingPathComponent("meta.json")),
            let meta = try? JSONDecoder().decode(BackupMeta.self, from: json),
            let data = try? Disk.data(at: folder.appendingPathComponent("config.bin")),
            let config = ConfigBlock(Array(data))
        else { throw Hi75Error.backupInvalid(Strings.backupDamaged) }
        return Entry(id: id, meta: meta, config: config)
    }
}

enum ToolInfo {
    static let version = "0.15.2"
    /// This build can write over Bluetooth and the 2.4G receiver, each behind a switch that is off until
    /// the user turns it on. `Scripts/make-dmg.sh` reads this line and checks that the guides say so.
    static let hasExperimentalWirelessWriting = true
}
