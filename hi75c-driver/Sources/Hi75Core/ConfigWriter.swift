import Foundation

/// The one path by which the config is written to the keyboard:
/// check model → read → compute → diff guard → back up → write → read back and compare.
///
/// Not thread-safe on its own; `KeyboardAccess` holds the device lock around it.
struct ConfigWriter {
    enum Outcome: Equatable {
        /// The keyboard already had these values; nothing was written.
        case unchanged(ValidatedConfig)
        case written(ValidatedConfig, backupID: String)

        var config: ValidatedConfig {
            switch self {
            case .unchanged(let config), .written(let config, _): return config
            }
        }
    }

    /// The keyboard needs this long after a write before the next transfer.
    static let settleTime: TimeInterval = 0.120
    static let retryDelay: TimeInterval = 0.250

    let transport: Transport
    let calibration: Calibration?
    let backupRoot: URL
    let now: () -> Date
    let sleep: (TimeInterval) -> Void
    /// Has no default: whoever adds a writer must decide what may interrupt it.
    let criticalSection: CriticalSection
    /// Replaced only by tests, to prove that the diff guard stops a buggy edit.
    var compute: (ConfigEdit, ValidatedConfig, Calibration?) throws -> ValidatedConfig = {
        try $0.result(from: $1, calibration: $2)
    }

    /// `fallback` is what to write when `edit` cannot be verified; by default the block that was
    /// there before. It is put back by the rules of a restore. `backupLabel` describes the pre-write backup; by default the edit does.
    @discardableResult
    func apply(
        _ edit: ConfigEdit, fallback: ValidatedConfig? = nil, backupLabel: BackupLabel? = nil
    ) throws -> Outcome {
        try criticalSection {
            try applyUninterrupted(
                edit, fallback: fallback, backupLabel: backupLabel ?? BackupLabel(reason: edit.backupReason))
        }
    }

    private func applyUninterrupted(
        _ edit: ConfigEdit, fallback: ValidatedConfig?, backupLabel: BackupLabel
    ) throws -> Outcome {
        let session = try Session.open(transport)
        let original = try session.readValidatedConfig()
        let target = try compute(edit, original, calibration)
        try DiffGuard.check(
            from: original, to: target,
            allowed: edit.allowedOffsets(current: original, calibration: calibration))
        let undoBlock = try fallback.map {
            try ConfigEdit.restore($0).result(from: original, calibration: calibration)
        } ?? original
        guard target != original else { return .unchanged(original) }

        // Throws, and so stops before the write, unless the backup is safely on disk.
        let backupID = try Backup.write(
            modelID: session.modelID, config: original.block, palette: nil, label: backupLabel,
            root: backupRoot, date: now()
        ).lastPathComponent

        let first = write(target, session)
        if first.actual == target.block { return .written(target, backupID: backupID) }
        sleep(Self.retryDelay)
        let second = Result { try session.readConfigUnchecked() }
        if (try? second.get()) == target.block { return .written(target, backupID: backupID) }

        let undo = write(undoBlock, session)
        let actual = (try? second.get()) ?? first.actual
        throw Hi75Error.writeVerificationFailed(
            WriteFailure(
                restoredOriginal: undo.actual == original.block,
                differences: actual.map(target.block.changes(to:)) ?? [],
                cause: (first.error ?? second.error).map(LocalizedText.init(describing:)),
                backupID: backupID))
    }

    /// Never throws: after a write was attempted, a transfer error means "state unknown",
    /// which the caller must resolve, not escape from.
    private func write(_ block: ValidatedConfig, _ session: Session) -> (actual: ConfigBlock?, error: Error?) {
        let sent = Result { try transport.writeConfig(block) }
        sleep(Self.settleTime)
        let readBack = Result { try session.readConfigUnchecked() }
        return (try? readBack.get(), sent.error ?? readBack.error)
    }
}

/// What is known after a write that could not be confirmed.
public struct WriteFailure: Equatable, Sendable {
    /// True only when the pre-write block was read back intact.
    public let restoredOriginal: Bool
    /// `before` is the byte that was written, `after` the byte that was read back.
    /// Empty when the keyboard could not be read at all.
    public let differences: [ByteChange]
    public let cause: LocalizedText?
    /// The backup that holds the pre-write block.
    public let backupID: String

    /// What went wrong, without a word about the state the keyboard is in now.
    var summary: LocalizedText { summary(of: "cfg") }

    /// `block` names the bytes that were written.
    func summary(of block: String) -> LocalizedText {
        var parts = [Strings.writeFailed]
        if let cause { parts.append(cause) }
        if !differences.isEmpty {
            let shown = differences.prefix(4).map {
                Strings.byteDiffers("\(block)[\($0.offset)]", wanted: Hex.byte($0.before), found: Hex.byte($0.after))
            }
            parts.append(Strings.bytesDiffer(differences.count, .joined(shown, separator: "; ")))
        }
        return .joined(parts)
    }
}

private extension Result {
    var error: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
