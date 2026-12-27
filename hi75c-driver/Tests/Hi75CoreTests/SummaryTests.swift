import XCTest

@testable import Hi75Core

final class SummaryTests: XCTestCase {
    /// Four brightness/speed steps on effect 5 whose slot starts at `slot`.
    private func run(slot: Int) -> [StepResult] {
        let low = Fixture.config([slot: 2, slot + 1: 0x23])
        let bright = Fixture.config([slot: 3, slot + 1: 0x23])
        let fast = Fixture.config([slot: 2, slot + 1: 0x33])
        return [
            Fixture.step("brightness-up", low, bright), Fixture.step("brightness-down", bright, low),
            Fixture.step("speed-up", low, fast), Fixture.step("speed-down", fast, low),
        ]
    }

    func testConsistentWithA() {
        let summary = CalibrationSummary.make(from: run(slot: 66))
        XCTAssertEqual(summary.verdict, .base58)
        XCTAssertEqual(summary.slotBase, 58)
        XCTAssertEqual(summary.brightnessValues, [2, 3, 2])
        XCTAssertEqual(summary.speedInHighNibble, true)
    }

    func testConsistentWithB() {
        let summary = CalibrationSummary.make(from: run(slot: 72))
        XCTAssertEqual(summary.verdict, .base64)
        XCTAssertEqual(summary.slotBase, 64)
        XCTAssertEqual(summary.speedInHighNibble, true)
    }

    func testSpeedInLowNibbleIsReported() {
        let before = Fixture.config([66: 2, 67: 0x23])
        let results = [
            Fixture.step("brightness-up", before, Fixture.config([66: 3, 67: 0x23])),
            Fixture.step("speed-up", before, Fixture.config([66: 2, 67: 0x24])),
        ]
        XCTAssertEqual(CalibrationSummary.make(from: results).speedInHighNibble, false)
    }

    private func assertAmbiguous(_ results: [StepResult], line: UInt = #line) {
        let summary = CalibrationSummary.make(from: results)
        XCTAssertEqual(summary.verdict, .ambiguous, line: line)
        XCTAssertNil(summary.slotBase, line: line)
        XCTAssertNil(summary.speedInHighNibble, line: line)
        XCTAssertEqual(summary.brightnessValues, [], line: line)
        XCTAssertTrue(summary.lines[0].vi.contains("KHÔNG kết luận"), line: line)
    }

    func testAmbiguousEvidence() {
        let base = Fixture.config()
        let brightnessA = Fixture.step("brightness-up", base, Fixture.config([66: 1]))
        // The two hypotheses each get one step.
        assertAmbiguous([brightnessA, Fixture.step("speed-up", base, Fixture.config([73: 0x10]))])
        // One step hits both slots.
        assertAmbiguous([Fixture.step("brightness-up", base, Fixture.config([66: 1, 72: 1]))])
        // Brightness alone is not enough.
        assertAmbiguous([brightnessA])
        // A step that lands somewhere else contradicts the rest.
        assertAmbiguous(run(slot: 66).dropLast() + [Fixture.step("speed-down", base, Fixture.config([30: 1]))])
        // The effect changed during the step.
        assertAmbiguous([Fixture.step("brightness-up", base, Fixture.config(effect: 6, [66: 1]))])
        // Effect 0 has no slot.
        assertAmbiguous([Fixture.step("brightness-up", Fixture.config(effect: 0), Fixture.config(effect: 0, [66: 1]))])
    }

    func testZeroDiff() {
        let config = Fixture.config()
        let summary = CalibrationSummary.make(from: [
            Fixture.step("brightness-up", config, config), Fixture.step("speed-up", config, nil),
        ])
        XCTAssertEqual(summary.verdict, .noDiff)
        XCTAssertNil(summary.slotBase)
        XCTAssertEqual(summary.zeroDiffSteps, ["brightness-up"])
        XCTAssertEqual(summary.skippedSteps, ["speed-up"])
        XCTAssertTrue(summary.lines.contains { $0.vi.contains("Bước không thấy thay đổi: brightness-up") })
    }

    func testBrightnessAlreadyAtMaximumStillAllowsAVerdict() {
        var results = run(slot: 66)
        let max = Fixture.config([66: 4])
        results[0] = Fixture.step("brightness-up", max, max)
        let summary = CalibrationSummary.make(from: results)
        XCTAssertEqual(summary.verdict, .base58)
        XCTAssertEqual(summary.zeroDiffSteps, ["brightness-up"])
    }
}
