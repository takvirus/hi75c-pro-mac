import Foundation

/// The one path by which a palette is written to the keyboard, with the same steps as
/// `ConfigWriter`: check model → read → compute → diff guard → keep the original → back up →
/// write → read back and compare → try reading again → undo.
///
/// The command line and `Controller+Palette` use it. Not thread-safe on its own; `KeyboardAccess` holds the device
/// lock around it.
struct PaletteWriter {
    enum Outcome: Equatable {
        /// The keyboard already had these colours; nothing was written.
        case unchanged(ValidatedPalette)
        case written(ValidatedPalette, changes: [ByteChange], backupID: String)
    }

    let transport: Transport
    let supportDirectory: URL
    let now: () -> Date
    let sleep: (TimeInterval) -> Void
    let criticalSection: CriticalSection
    /// Replaced only by tests, to prove that the diff guard stops a buggy edit.
    var compute: (PaletteEdit, ValidatedPalette) throws -> ValidatedPalette = { try $0.result(from: $1) }

    @discardableResult
    func apply(_ edit: PaletteEdit) throws -> Outcome {
        try criticalSection { try applyUninterrupted(edit) }
    }

    private func applyUninterrupted(_ edit: PaletteEdit) throws -> Outcome {
        let session = try Session.open(transport)
        let config = try session.readValidatedConfig()
        let original = try session.readValidatedPalette()
        let target = try compute(edit, original)
        try DiffGuard.check(from: original.bytes, to: target.bytes, allowed: edit.allowedOffsets())
        guard target != original else { return .unchanged(original) }

        // Both throw, and so stop before the write, unless the files are safely on disk.
        try OriginalPalette.keep(original, in: supportDirectory)
        let backupID = try Backup.write(
            modelID: session.modelID, config: config.block, palette: original.bytes,
            label: BackupLabel(reason: edit.backupReason), root: Backup.root(in: supportDirectory), date: now()
        ).lastPathComponent
        let written = Outcome.written(
            target, changes: Self.changes(from: original.bytes, to: target.bytes), backupID: backupID)

        let first = write(target, session)
        if first.actual == target.bytes { return written }
        sleep(ConfigWriter.retryDelay)
        let second = Result { try session.readPalette() }
        if (try? second.get()) == target.bytes { return written }

        let undo = write(original, session)
        let actual = (try? second.get()) ?? first.actual
        var cause = first.error
        if cause == nil, case .failure(let error) = second { cause = error }
        throw Hi75Error.paletteVerificationFailed(
            WriteFailure(
                restoredOriginal: undo.actual == original.bytes,
                differences: actual.map { Self.changes(from: target.bytes, to: $0) } ?? [],
                cause: cause.map(LocalizedText.init(describing:)), backupID: backupID))
    }

    /// Never throws: after a write was attempted, a transfer error means "state unknown".
    private func write(_ palette: ValidatedPalette, _ session: Session) -> (actual: [UInt8]?, error: Error?) {
        var failure: Error?
        do { try transport.writePalette(palette) } catch { failure = error }
        sleep(ConfigWriter.settleTime)
        do { return (try session.readPalette(), failure) } catch { return (nil, failure ?? error) }
    }

    static func changes(from before: [UInt8], to after: [UInt8]) -> [ByteChange] {
        zip(before, after).enumerated().compactMap { offset, pair in
            pair.0 == pair.1 ? nil : ByteChange(offset: offset, before: pair.0, after: pair.1)
        }
    }
}

public enum OriginalPaletteState: String, Codable, Sendable {
    /// No palette was ever written from this Mac.
    case none
    case saved
    /// The file is there but cannot be used.
    case damaged
}

/// The palette the keyboard had before this tool first wrote one. The file is made once and
/// never replaced, whatever happens to the backups.
enum OriginalPalette {
    /// Names it on the command line, where a backup id is expected.
    static let id = "original"

    static func url(in supportDirectory: URL) -> URL {
        supportDirectory.appendingPathComponent("original-palette.bin")
    }

    static func load(from supportDirectory: URL) throws -> SavedPalette {
        guard let data = try? Data(contentsOf: url(in: supportDirectory)) else { throw Hi75Error.backupNotFound(id) }
        return try SavedPalette(Array(data))
    }

    static func state(in supportDirectory: URL) -> OriginalPaletteState {
        guard FileManager.default.fileExists(atPath: url(in: supportDirectory).path) else { return .none }
        return (try? load(from: supportDirectory)) == nil ? .damaged : .saved
    }

    /// Does nothing when a sound file is there. A damaged one is neither used nor replaced.
    static func keep(_ palette: ValidatedPalette, in supportDirectory: URL) throws {
        let target = url(in: supportDirectory)
        try Storage.perform {
            if !FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
                // Moved into place whole: moving fails when the target exists.
                let draft = supportDirectory.appendingPathComponent("original-palette-\(UUID().uuidString).tmp")
                defer { try? FileManager.default.removeItem(at: draft) }
                try Data(palette.bytes).write(to: draft, options: .withoutOverwriting)
                try FileManager.default.moveItem(at: draft, to: target)
                guard try Data(contentsOf: target) == Data(palette.bytes) else {
                    throw Hi75Error.file(Strings.readBackDiffers(target.lastPathComponent))
                }
            }
        }
        do { _ = try load(from: supportDirectory) } catch {
            throw Hi75Error.file(Strings.originalPaletteDamaged(target.path))
        }
    }
}
