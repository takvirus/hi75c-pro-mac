import Foundation

extension CLI {
    /// Takes the lock for this one read only, so the app and other commands get their turn
    /// between two polls and while the user is thinking.
    private func readConfig() throws -> ConfigBlock {
        try context.keyboard.withDevice { try Session.open($0).readConfig() }
    }

    func watch(interval: TimeInterval, onceAfter: TimeInterval?) throws {
        let isInterrupted = context.catchInterrupt()
        var previous = try readConfig()

        if let onceAfter {
            context.sleep(onceAfter)
            let changes = previous.changes(to: try readConfig())
            if changes.isEmpty { say(Strings.noChange) }
            changes.forEach { say(Annotator.line(for: $0)) }
            return
        }

        say(Strings.watching)
        while !isInterrupted(), !context.isOutputClosed() {
            context.sleep(interval)
            if isInterrupted() { break }
            let current = try readConfig()
            previous.changes(to: current).forEach { say(Annotator.line(for: $0)) }
            previous = current
        }
        say(Strings.stopped)
    }

    func learn() throws {
        // Fail before asking for anything.
        let modelID = try context.keyboard.withDevice { try Session.open($0).modelID }
        say(Strings.learnIntroduction(LearnStep.all.count))
        say(Strings.learnHowTo)

        var results: [StepResult] = []
        var failure: Error?
        do {
            for (index, step) in LearnStep.all.enumerated() {
                say(Strings.learnStep(index + 1, of: LearnStep.all.count, step.instruction))
                results.append(try run(step))
            }
        } catch {
            failure = error // keep the steps already recorded; rethrown below
        }

        if !results.isEmpty { try report(results, modelID: modelID) }
        if let failure { throw failure }
    }

    private func run(_ step: LearnStep) throws -> StepResult {
        let before = try readConfig()
        guard let answer = context.readLine() else { throw Hi75Error.inputClosed }
        if answer.trimmingCharacters(in: .whitespaces).lowercased() == "s" {
            say(Strings.skipped)
            return StepResult(step: step, before: before, after: nil)
        }
        let result = StepResult(step: step, before: before, after: try readConfig())
        if result.changes.isEmpty { say(Strings.nothingChanged) }
        result.changes.forEach { context.out("  " + Annotator.line(for: $0)[context.language]) }
        return result
    }

    private func report(_ results: [StepResult], modelID: UInt8) throws {
        let summary = CalibrationSummary.make(from: results)
        say(Strings.summaryHeading)
        summary.lines.forEach { context.out("- " + $0[context.language]) }

        let date = context.now()
        let file = CalibrationFile(
            modelID: modelID, timestamp: Storage.isoStamp(date), results: results, summary: summary)
        let url = try Storage.perform {
            let folder = context.supportDirectory
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = Storage.freshURL(in: folder, name: "calibration-" + Storage.fileStamp(date), suffix: ".json")
            try Storage.writeJSON(file, to: url)
            return url
        }
        say(Strings.resultSaved(url.path))
    }
}
