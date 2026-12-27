public enum Hi75Error: Error, Equatable {
    case deviceNotFound
    case wrongModel(UInt8)
    case accessDenied
    /// Another process or thread holds the keyboard.
    case busy
    case usb(operation: LocalizedText, code: LocalizedText)
    case badReply(ReadCommand, reason: LocalizedText, head: [UInt8])
    case badTrailer([UInt8])
    case file(LocalizedText)
    case inputClosed
    case usage(LocalizedText)
    case notCalibrated
    /// `allowed` is ascending and may have gaps.
    case outOfRange(field: LocalizedText, value: Int, allowed: [Int])
    /// The measurements do not add up to a calibration.
    case calibrationInconclusive(LocalizedText)
    case effectNotAdjustable(Int)
    case selfTestNotApplicable(LocalizedText)
    case selfTestFailed(LocalizedText)
    /// An edit tried to change offsets it has no business touching. Always a bug here.
    case editOutOfBounds([Int])
    case writeVerificationFailed(WriteFailure)
    /// What was read, or would be written, cannot be a palette.
    case paletteInvalid(LocalizedText)
    case paletteEditOutOfBounds([Int])
    case paletteVerificationFailed(WriteFailure)
    /// The colour is in the palette, but the effect could not be made to use it, for this reason.
    case colourNotSelected(LocalizedText)
    case backupNotFound(String)
    case backupInvalid(LocalizedText)
    case unknownMethod(String)
    case invalidParams(LocalizedText)

    public var exitCode: Int32 {
        switch self {
        case .deviceNotFound: return 2
        case .wrongModel: return 3
        case .accessDenied, .busy, .usb, .badReply, .badTrailer, .file, .inputClosed, .notCalibrated,
            .calibrationInconclusive, .effectNotAdjustable, .selfTestNotApplicable, .selfTestFailed, .editOutOfBounds,
            .writeVerificationFailed, .paletteInvalid, .paletteEditOutOfBounds, .paletteVerificationFailed, .colourNotSelected,
            .backupNotFound, .backupInvalid:
            return 4
        case .usage, .outOfRange, .unknownMethod, .invalidParams: return 64
        }
    }

    /// Stable identifier for the GUI. Never rename one.
    public var code: String {
        switch self {
        case .deviceNotFound: return "device_not_found"
        case .wrongModel: return "wrong_model"
        case .accessDenied: return "access_denied"
        case .busy: return "busy"
        case .usb: return "usb_error"
        case .badReply: return "bad_reply"
        case .badTrailer: return "bad_trailer"
        case .file: return "file_error"
        case .inputClosed: return "input_closed"
        case .usage: return "usage"
        case .notCalibrated: return "not_calibrated"
        case .outOfRange: return "out_of_range"
        case .calibrationInconclusive: return "calibration_inconclusive"
        case .effectNotAdjustable: return "effect_not_adjustable"
        case .selfTestNotApplicable: return "self_test_not_applicable"
        case .selfTestFailed: return "self_test_failed"
        case .editOutOfBounds: return "edit_out_of_bounds"
        case .writeVerificationFailed: return "write_verification_failed"
        case .paletteInvalid: return "palette_invalid"
        case .paletteEditOutOfBounds: return "palette_edit_out_of_bounds"
        case .paletteVerificationFailed: return "palette_verification_failed"
        case .colourNotSelected: return "colour_not_selected"
        case .backupNotFound: return "backup_not_found"
        case .backupInvalid: return "backup_invalid"
        case .unknownMethod: return "unknown_method"
        case .invalidParams: return "invalid_params"
        }
    }
}

extension Hi75Error {
    /// What the user is told, in every language. There is on purpose no `errorDescription`: whoever
    /// shows an error has to say in which language, see `LocalizedText(describing:)`.
    public var text: LocalizedText {
        switch self {
        case .deviceNotFound: return Strings.deviceNotFound
        case .wrongModel(let id): return Strings.wrongModel(Hex.byte(id))
        case .accessDenied: return Strings.accessDenied
        case .busy: return Strings.busy
        case .usb(let operation, let code): return Strings.usbError(during: operation, code: code)
        case .badReply(let cmd, let reason, let head):
            return Strings.badReply(command: Hex.byte(cmd.rawValue), reason: reason, head: Hex.string(head))
        case .badTrailer(let tail): return Strings.badTrailer(Hex.string(tail))
        case .file(let detail): return Strings.fileError(detail)
        case .inputClosed: return Strings.inputClosed
        case .usage(let detail): return Strings.usage(detail)
        case .notCalibrated: return Strings.notCalibrated
        case .outOfRange(let field, let value, let allowed):
            if let low = allowed.first, let high = allowed.last, allowed == Array(low...high) {
                return Strings.outOfRange(field, value: value, from: low, to: high)
            }
            return Strings.outOfRange(field, value: value, allowed: NumberRuns.text(allowed))
        case .calibrationInconclusive(let reason): return Strings.calibrationInconclusive(reason)
        case .effectNotAdjustable(let effect):
            return Strings.effectNotAdjustable(effect, adjustable: NumberRuns.text(FirmwareEffects.adjustable))
        case .selfTestNotApplicable(let reason): return Strings.selfTestNotApplicable(reason)
        case .selfTestFailed(let detail): return Strings.selfTestFailed(detail)
        case .editOutOfBounds(let offsets): return Strings.editOutOfBounds(Self.list(offsets))
        case .writeVerificationFailed(let failure):
            return .joined([failure.summary, failure.restoredOriginal
                ? Strings.configPutBack(backup: failure.backupID) : Strings.configNotPutBack(backup: failure.backupID)])
        case .paletteInvalid(let problem): return Strings.paletteInvalid(problem)
        case .paletteEditOutOfBounds(let offsets): return Strings.paletteEditOutOfBounds(Self.list(offsets))
        case .paletteVerificationFailed(let failure):
            return .joined([failure.summary(of: "pal"), failure.restoredOriginal
                ? Strings.palettePutBack(backup: failure.backupID) : Strings.paletteNotPutBack(backup: failure.backupID)])
        case .colourNotSelected(let reason): return Strings.colourNotSelected(reason)
        case .backupNotFound(let id): return Strings.backupNotFound(id)
        case .backupInvalid(let reason): return Strings.backupInvalid(reason)
        case .unknownMethod(let name): return Strings.unknownMethod(name)
        case .invalidParams(let detail): return Strings.invalidParams(detail)
        }
    }

    private static func list(_ offsets: [Int]) -> String { offsets.map(String.init).joined(separator: ", ") }
}
