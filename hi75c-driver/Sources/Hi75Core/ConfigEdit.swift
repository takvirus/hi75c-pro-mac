/// The only changes that can be made to the keyboard's config.
enum ConfigEdit: Equatable {
    /// Fields left nil keep the target slot's current value.
    case lighting(effect: Int? = nil, brightness: Int? = nil, speed: Int? = nil, color: Int? = nil)
    /// When the keyboard goes to sleep without its cable: units of 30 s, 0 for never. The offset
    /// and the unit come from other projects; whether this model obeys is not confirmed.
    case sleepTimer(Int)
    /// What turning the knob does: 1 lighting, 0 volume. Not confirmed on this model either.
    case knobMode(Int)
    /// Lowers one brightness byte that no visible effect is using. For `selftest-write` only.
    case selfTestToggle
    /// Puts a backed-up block back, except for two bytes: the OS mode stays what it is now, as it
    /// is the user's choice on the keyboard and no lighting setting, and the flag follows the effect.
    case restore(ValidatedConfig)

    /// The effect numbers the slot table has room for. Not all of them exist.
    static let effects = 1...18
    /// The effects that can be chosen: those that exist.
    static let selectableEffects = FirmwareEffects.fnCycle
    static let speeds = 0...4
    static let colors = 0...7
    static let sleepTimers = 0...40
    static let knobModes = 0...1

    /// The brightness byte of effect 19 (slot base 58) or effect 16 (slot base 64).
    static let selfTestOffset = 94
    private static let selfTestEffects: Set<UInt8> = [16, 19]

    /// Stored with the backup taken before this edit, unless the caller of `ConfigWriter.apply`
    /// labels it; shown to the user.
    var backupReason: BackupReason {
        switch self {
        case .lighting: return .beforeLighting
        case .sleepTimer: return .beforeSleepTimer
        case .knobMode: return .beforeKnobMode
        case .selfTestToggle: return .beforeSelfTest
        case .restore: return .beforeRestore
        }
    }

    /// The block this edit would produce. Pure: nothing is sent.
    func result(from current: ValidatedConfig, calibration: Calibration?) throws -> ValidatedConfig {
        var bytes = current.bytes
        switch self {
        case .restore(let backup):
            let osMode = bytes[ConfigField.osMode]
            bytes = backup.bytes
            bytes[ConfigField.osMode] = osMode
            bytes[ConfigField.customFlag] = FirmwareEffects.customFlag(for: backup.effectID)
        case .sleepTimer(let value):
            try Self.check(value, Strings.sleepTimerField, Array(Self.sleepTimers))
            bytes[ConfigField.sleepTimer] = UInt8(value)
        case .knobMode(let value):
            try Self.check(value, Strings.knobModeField, Array(Self.knobModes))
            bytes[ConfigField.knobMode] = UInt8(value)
        case .selfTestToggle:
            guard bytes[Self.selfTestOffset] == 4 else {
                throw Hi75Error.selfTestNotApplicable(
                    Strings.selfTestByteDiffers(offset: Self.selfTestOffset, bytes[Self.selfTestOffset]))
            }
            guard !Self.selfTestEffects.contains(current.effectID) else {
                throw Hi75Error.selfTestNotApplicable(Strings.selfTestByteInUse(current.effectID))
            }
            bytes[Self.selfTestOffset] = 3
        case .lighting(let effect, let brightness, let speed, let color):
            guard let calibration else { throw Hi75Error.notCalibrated }
            try Self.check(effect, Strings.effectField, Self.selectableEffects)
            try Self.check(brightness, Strings.brightnessField, Array(0...calibration.brightnessMax))
            try Self.check(speed, Strings.speedField, Array(Self.speeds))
            try Self.check(color, Strings.colourField, Array(Self.colors))
            let slot = try Self.slot(effect: effect, current: current, calibration: calibration)
            if let effect { bytes[ConfigField.effectID] = UInt8(effect) }
            bytes[ConfigField.customFlag] = FirmwareEffects.customFlag(for: bytes[ConfigField.effectID])
            if let slot {
                if let brightness { bytes[slot] = UInt8(brightness) }
                if let speed { bytes[slot + 1] = UInt8(speed) << 4 | bytes[slot + 1] & 0x0F }
                if let color { bytes[slot + 1] = bytes[slot + 1] & 0xF0 | UInt8(color) }
            } else if brightness != nil || speed != nil || color != nil {
                throw Hi75Error.effectNotAdjustable(FirmwareEffects.off)
            }
        }
        guard let result = ValidatedConfig(bytes) else {
            throw Hi75Error.editOutOfBounds([ConfigBlock.trailerOffset, ConfigBlock.trailerOffset + 1])
        }
        return result
    }

    /// Every offset this edit may touch, checked by `DiffGuard`.
    func allowedOffsets(current: ValidatedConfig, calibration: Calibration?) throws -> Set<Int> {
        switch self {
        case .restore: return Set(0..<ConfigBlock.trailerOffset).subtracting([ConfigField.osMode])
        case .sleepTimer: return [ConfigField.sleepTimer]
        case .knobMode: return [ConfigField.knobMode]
        case .selfTestToggle: return [Self.selfTestOffset]
        case .lighting(let effect, _, _, _):
            guard let calibration else { throw Hi75Error.notCalibrated }
            let slot = try Self.slot(effect: effect, current: current, calibration: calibration)
            let always: Set = [ConfigField.customFlag, ConfigField.effectID]
            return slot.map { always.union([$0, $0 + 1]) } ?? always
        }
    }

    private static func check(_ value: Int?, _ field: LocalizedText, _ allowed: [Int]) throws {
        guard let value, !allowed.contains(value) else { return }
        throw Hi75Error.outOfRange(field: field, value: value, allowed: allowed)
    }

    /// Brightness offset of the target effect: the new one if given, else the current one.
    /// Nil for `FirmwareEffects.off`, which has no slot. Throws for an effect that does not exist,
    /// which the keyboard can still be set to.
    private static func slot(effect: Int?, current: ValidatedConfig, calibration: Calibration) throws -> Int? {
        let target = effect ?? Int(current.effectID)
        if target == FirmwareEffects.off { return nil }
        guard FirmwareEffects.adjustable.contains(target),
            let slot = calibration.slotBase.slotOffset(effect: UInt8(target))
        else {
            throw Hi75Error.effectNotAdjustable(target)
        }
        return slot
    }
}

/// Knows nothing about how a block was computed; only compares what changed to what may change.
enum DiffGuard {
    static func check(from current: ValidatedConfig, to result: ValidatedConfig, allowed: Set<Int>) throws {
        let trailer = ConfigBlock.trailerOffset..<ConfigBlock.size
        let stray = current.block.changes(to: result.block).map(\.offset).filter {
            !allowed.contains($0) || trailer.contains($0)
        }
        guard stray.isEmpty else { throw Hi75Error.editOutOfBounds(stray) }
    }
}
