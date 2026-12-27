/// One guided step of `learn`: a shortcut the user presses on the keyboard itself.
struct LearnStep: Equatable {
    let id: String
    let instruction: LocalizedText

    static let all: [LearnStep] = [
        .init(id: "brightness-up", instruction: Strings.pressBrighter),
        .init(id: "brightness-down", instruction: Strings.pressDimmer),
        .init(id: "speed-up", instruction: Strings.pressFaster),
        .init(id: "speed-down", instruction: Strings.pressSlower),
        .init(id: "color-next", instruction: Strings.pressNextColour),
        .init(id: "effect-next", instruction: Strings.pressNextEffect),
        .init(id: "effect-next-2", instruction: Strings.pressNextEffectAgain),
        .init(id: "knob-light", instruction: Strings.pressKnobLight),
        .init(id: "os-win", instruction: Strings.pressWindows),
        .init(id: "os-mac", instruction: Strings.pressMac),
    ]
}

/// What was observed during one step. `after` is nil when the user skipped it.
struct StepResult: Equatable {
    let step: LearnStep
    let before: ConfigBlock
    let after: ConfigBlock?

    var isSkipped: Bool { after == nil }
    var changes: [ByteChange] { after.map(before.changes(to:)) ?? [] }
}

struct CalibrationFile: Codable, Equatable {
    struct Step: Codable, Equatable {
        let id: String
        let instruction: LocalizedText
        let skipped: Bool
        let diff: [ByteChange]
        let beforeHex: String
        let afterHex: String?
    }

    let toolVersion: String
    let modelID: String
    let timestamp: String
    /// False when the run stopped early; the steps recorded so far are still valid.
    let completed: Bool
    let steps: [Step]
    let summary: CalibrationSummary

    init(modelID: UInt8, timestamp: String, results: [StepResult], summary: CalibrationSummary) {
        toolVersion = ToolInfo.version
        self.modelID = Hex.byte(modelID)
        self.timestamp = timestamp
        completed = results.count == LearnStep.all.count
        steps = results.map {
            Step(
                id: $0.step.id, instruction: $0.step.instruction, skipped: $0.isSkipped, diff: $0.changes,
                beforeHex: Hex.string($0.before.bytes), afterHex: ($0.after?.bytes).map { Hex.string($0) })
        }
        self.summary = summary
    }
}
