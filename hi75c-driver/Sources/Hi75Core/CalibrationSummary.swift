/// The conclusion of a `learn` run. Claims a slot base only when a brightness step AND a
/// speed step both point at it and no step points elsewhere.
struct CalibrationSummary: Codable, Equatable {
    enum Verdict: String, Codable {
        case base58 = "base-58"
        case base64 = "base-64"
        case ambiguous
        case noDiff = "no-diff"
    }

    let verdict: Verdict
    let slotBase: Int?
    /// Brightness values seen, in order, without consecutive repeats. Empty without a verdict.
    let brightnessValues: [UInt8]
    /// Nil when there is no verdict or the speed steps disagree with each other.
    let speedInHighNibble: Bool?
    let zeroDiffSteps: [String]
    let skippedSteps: [String]
    /// The same conclusions as readable sentences.
    let lines: [LocalizedText]

    static func make(from results: [StepResult]) -> CalibrationSummary {
        let brightness = readings(results, ids: ["brightness-up", "brightness-down"], byteInSlot: 0)
        let speed = readings(results, ids: ["speed-up", "speed-down"], byteInSlot: 1)
        let all = brightness + speed
        let zeroDiff = results.filter { !$0.isSkipped && $0.changes.isEmpty }.map(\.step.id)
        let skipped = results.filter(\.isSkipped).map(\.step.id)

        let supported = Set(all.compactMap(\.evidence.hypothesis))
        let hasContradiction = all.contains { $0.evidence.isContradiction }
        let coversBoth = brightness.contains { $0.evidence.hypothesis != nil }
            && speed.contains { $0.evidence.hypothesis != nil }

        var lines: [LocalizedText] = []
        var verdict = Verdict.ambiguous
        var base: SlotHypothesis?
        var values: [UInt8] = []
        var highNibble: Bool?

        if all.allSatisfy({ $0.evidence == .none }) {
            verdict = .noDiff
            lines.append(Strings.noChangeInSteps)
        } else if supported.count == 1, let only = supported.first, coversBoth, !hasContradiction {
            verdict = only == .a ? .base58 : .base64
            base = only
            lines.append(Strings.stepsAgree(only.label))
            for change in brightness.compactMap(\.slotChange) {
                for value in [change.before, change.after] where values.last != value { values.append(value) }
            }
            lines.append(Strings.brightnessSeen(values.map(String.init).joined(separator: " → ")))
            let nibbles = Set(speed.compactMap(\.slotChange).map(changedNibbles))
            if nibbles.count == 1, let nibble = nibbles.first {
                highNibble = nibble == .high
                lines.append(Strings.speedChanges(nibble.text))
            } else {
                lines.append(Strings.speedStepsDisagree)
            }
        } else {
            lines.append(Strings.evidenceUnclear)
        }

        // Without a verdict, show what each step pointed at; with one, only the leftovers.
        for reading in all where base == nil || reading.hasExtraChanges {
            if let detail = reading.detail { lines.append(detail) }
        }
        if !zeroDiff.isEmpty { lines.append(Strings.stepsWithoutChange(zeroDiff.joined(separator: ", "))) }
        if !skipped.isEmpty { lines.append(Strings.stepsSkipped(skipped.joined(separator: ", "))) }
        if results.count < LearnStep.all.count {
            lines.append(Strings.stepsRecorded(results.count, of: LearnStep.all.count))
        }
        return CalibrationSummary(
            verdict: verdict, slotBase: base?.rawValue, brightnessValues: values, speedInHighNibble: highNibble,
            zeroDiffSteps: zeroDiff, skippedSteps: skipped, lines: lines)
    }
}

// MARK: - Evidence from a single step

private enum Evidence: Equatable {
    case none // skipped or nothing changed
    case supports(SlotHypothesis)
    case both
    case neither
    case effectChanged
    case noSlotForEffect

    var hypothesis: SlotHypothesis? {
        if case .supports(let hypothesis) = self { return hypothesis }
        return nil
    }

    var isContradiction: Bool { self != .none && hypothesis == nil }

    var text: LocalizedText {
        switch self {
        case .none: return Strings.evidenceNone
        case .supports(let hypothesis): return Strings.evidenceSupports(hypothesis.label)
        case .both: return Strings.evidenceBoth
        case .neither: return Strings.evidenceNeither
        case .effectChanged: return Strings.evidenceEffectChanged
        case .noSlotForEffect: return Strings.evidenceNoSlot
        }
    }
}

private enum Nibbles {
    case high, low, both

    var text: LocalizedText {
        switch self {
        case .high: return Strings.highHalf
        case .low: return Strings.lowHalf
        case .both: return Strings.bothHalves
        }
    }
}

private func changedNibbles(_ change: ByteChange) -> Nibbles {
    let flipped = change.before ^ change.after
    if flipped & 0x0F == 0 { return .high }
    return flipped & 0xF0 == 0 ? .low : .both
}

private struct Reading {
    let result: StepResult
    let evidence: Evidence
    /// The change at the slot byte the evidence points at.
    let slotChange: ByteChange?

    var hasExtraChanges: Bool { slotChange != nil && result.changes.count > 1 }

    var detail: LocalizedText? {
        guard evidence != .none else { return nil }
        let diff = result.changes.map(\.text).joined(separator: ", ")
        return Strings.stepEvidence(result.step.id, effect: result.before.effectID, evidence.text, changes: diff)
    }

    init(_ result: StepResult, byteInSlot: Int) {
        self.result = result
        let changes = result.changes
        let effect = result.before.effectID
        let hits = SlotHypothesis.allCases.compactMap { hypothesis -> (SlotHypothesis, ByteChange)? in
            guard let slot = hypothesis.slotOffset(effect: effect),
                let change = changes.first(where: { $0.offset == slot + byteInSlot })
            else { return nil }
            return (hypothesis, change)
        }

        if changes.isEmpty {
            evidence = .none
        } else if changes.contains(where: { $0.offset == ConfigField.effectID }) {
            evidence = .effectChanged
        } else if SlotHypothesis.allCases.allSatisfy({ $0.slotOffset(effect: effect) == nil }) {
            evidence = .noSlotForEffect
        } else if hits.count == 1 {
            evidence = .supports(hits[0].0)
        } else {
            evidence = hits.isEmpty ? .neither : .both
        }
        slotChange = evidence.hypothesis == nil ? nil : hits[0].1
    }
}

private func readings(_ results: [StepResult], ids: [String], byteInSlot: Int) -> [Reading] {
    results.filter { ids.contains($0.step.id) }.map { Reading($0, byteInSlot: byteInSlot) }
}
