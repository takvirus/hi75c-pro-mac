/// Offsets in the config block. `effectID` and `customFlag` (see `FirmwareEffects`) are confirmed
/// and written; `osMode` is confirmed and only read. `sleepTimer` and `knobMode` are written on the
/// word of other projects, not confirmed on this model. `debounce` is only shown: sources disagree
/// on its scale (0-4 or 1-5) and on a copy of it in byte 2, which this keyboard does not keep.
enum ConfigField {
    static let debounce = 3
    static let customFlag = FirmwareEffects.customFlagOffset
    static let effectID = 10
    static let sleepTimer = 24
    static let knobMode = 26
    static let osMode = OSMode.configOffset
}

/// Where the per-effect `[brightness][speed << 4 | colour]` pairs start. Reverse-engineering
/// projects disagree, so both candidates are shown until a `Calibration` settles it.
public enum SlotHypothesis: Int, CaseIterable, Sendable {
    case a = 58
    case b = 64

    var label: LocalizedText {
        switch self {
        case .a: return Strings.hypothesisA
        case .b: return Strings.hypothesisB
        }
    }

    /// Offset of the brightness byte (speed/colour is the next one), or nil when the
    /// effect has no slot. Under B, effect 32 would land on the trailer, so it has none.
    func slotOffset(effect: UInt8) -> Int? {
        guard (1...32).contains(effect) else { return nil }
        let offset = rawValue + 2 * (Int(effect) - 1)
        return offset + 1 < ConfigBlock.trailerOffset ? offset : nil
    }

    /// The effect whose slot contains `offset`, if any.
    func effect(at offset: Int) -> Int? {
        guard offset >= rawValue else { return nil }
        let effect = (offset - rawValue) / 2 + 1
        guard effect <= 32, slotOffset(effect: UInt8(effect)) != nil else { return nil }
        return effect
    }
}

enum Annotator {
    /// What a changed offset might mean, or nil when there is no hypothesis for it.
    static func describe(offset: Int) -> LocalizedText? {
        switch offset {
        case ConfigField.customFlag: return Strings.maybeCustomFlag
        case ConfigField.effectID: return Strings.effectNumber
        case ConfigField.sleepTimer: return Strings.maybeSleepTimer
        case ConfigField.debounce: return Strings.maybeDebounce
        case ConfigField.knobMode: return Strings.maybeKnobMode
        case ConfigField.osMode: return Strings.osModeMeaning
        case ConfigBlock.trailerOffset...: return Strings.endMark
        default: break
        }
        let readings = SlotHypothesis.allCases.compactMap { hypothesis -> LocalizedText? in
            guard let effect = hypothesis.effect(at: offset) else { return nil }
            let isBrightness = (offset - hypothesis.rawValue) % 2 == 0
            return isBrightness
                ? Strings.brightnessOfEffect(hypothesis.label, effect) : Strings.speedAndColourOfEffect(hypothesis.label, effect)
        }
        return readings.isEmpty ? nil : .joined(readings, separator: "; ")
    }

    static func line(for change: ByteChange) -> LocalizedText {
        let text = LocalizedText(verbatim: change.text)
        return describe(offset: change.offset).map { .joined([text, $0], separator: "  ← ") } ?? text
    }

    static func fields(of config: ConfigBlock) -> [LocalizedText] {
        let effect = config.effectID
        var lines = [
            Strings.effectNumberField(effect),
            Strings.customFlagField(config[ConfigField.customFlag]),
            Strings.sleepTimerField(config[ConfigField.sleepTimer]),
            Strings.knobModeField(config[ConfigField.knobMode]),
            Strings.debounceField(config[ConfigField.debounce]),
            Strings.osModeField(config[ConfigField.osMode]),
        ]
        for hypothesis in SlotHypothesis.allCases {
            guard let slot = hypothesis.slotOffset(effect: effect) else {
                lines.append(Strings.noSlot(hypothesis.label, effect: effect))
                continue
            }
            let packed = config[slot + 1]
            lines.append(Strings.slotContents(
                hypothesis.label, slot: slot, brightness: config[slot], next: slot + 1, packed: Hex.byte(packed),
                speed: packed >> 4, colour: packed & 0x0F))
        }
        return lines
    }
}
