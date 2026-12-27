/// Draws a conclusion from one key press, or says why it cannot. Never guesses.
enum CalibrationAnalyzer {
    enum Analysis: Equatable {
        case brightness(slotBase: SlotHypothesis, change: ByteChange)
        case speed(slotBase: SlotHypothesis, fasterIsHigher: Bool, change: ByteChange)
        case inconclusive(reason: LocalizedText, changedOffsets: [Int])
    }

    /// The user pressed "brighter" or "dimmer" once.
    static func analyze(before: ValidatedConfig, after: ValidatedConfig) -> Analysis {
        analyze(before, after, byteInSlot: 0) { change, base in
            abs(Int(change.after) - Int(change.before)) == 1 ? .brightness(slotBase: base, change: change) : nil
        }
    }

    /// The user pressed "faster" once.
    static func analyzeSpeed(before: ValidatedConfig, after: ValidatedConfig) -> Analysis {
        analyze(before, after, byteInSlot: 1) { change, base in
            let step = Int(change.after >> 4) - Int(change.before >> 4)
            guard abs(step) == 1, change.after & 0x0F == change.before & 0x0F else { return nil }
            return .speed(slotBase: base, fasterIsHigher: step > 0, change: change)
        }
    }

    private static func analyze(
        _ before: ValidatedConfig, _ after: ValidatedConfig, byteInSlot: Int,
        conclude: (ByteChange, SlotHypothesis) -> Analysis?
    ) -> Analysis {
        let changes = before.block.changes(to: after.block)
        func inconclusive(_ reason: LocalizedText) -> Analysis {
            .inconclusive(reason: reason, changedOffsets: changes.map(\.offset))
        }
        guard let change = changes.first else { return inconclusive(Strings.noByteChanged) }
        guard changes.count == 1 else { return inconclusive(Strings.bytesChanged(changes.count)) }
        let effect = Int(before.effectID)
        guard ConfigEdit.effects.contains(effect) else {
            return inconclusive(Strings.effectOutsideSlots(effect))
        }
        guard let base = SlotHypothesis(rawValue: change.offset - byteInSlot - 2 * (effect - 1)) else {
            return inconclusive(Strings.offsetFitsNoSlot(change.offset, effect: effect))
        }
        return conclude(change, base)
            ?? inconclusive(Strings.notOneStep(change.text))
    }
}
