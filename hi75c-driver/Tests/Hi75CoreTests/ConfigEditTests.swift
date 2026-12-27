import XCTest

@testable import Hi75Core

final class ConfigEditTests: XCTestCase {
    private func changed(_ a: ValidatedConfig, _ b: ValidatedConfig) -> Set<Int> {
        Set((0..<128).filter { a.bytes[$0] != b.bytes[$0] })
    }

    func testRealFixtureIsTheDump() {
        XCTAssertEqual(Fixture.real.bytes.count, 128)
        XCTAssertEqual(Array(Fixture.real.bytes[0..<16]), [0, 3, 3, 2, 0, 0, 4, 4, 7, 0, 8, 0x20, 3, 0, 0, 0])
        XCTAssertEqual(Array(Fixture.real.bytes[16..<32]), [0, 0, 1, 0, 2, 1, 0, 0xFF, 2, 0, 0, 3, 1, 0, 3, 1])
        // The sha256 in the meta.json of the backup that `probe` made from the real keyboard.
        XCTAssertEqual(
            Hex.sha256(Fixture.real.bytes), "5f7be51be12a0627e6538b87f83f5f5db05e2731194058d24f6aa3a8f5d9866a")
        XCTAssertEqual(Fixture.real.effectID, 8)
        XCTAssertEqual(Fixture.real[94], 4)
    }

    func testValidatedConfigRefusesAnythingButAFullBlockWithTrailer() {
        let good = Fixture.real.bytes
        XCTAssertNotNil(ValidatedConfig(good))
        XCTAssertNil(ValidatedConfig([UInt8](repeating: 0, count: 128)))
        XCTAssertNil(ValidatedConfig([]))
        XCTAssertNil(ValidatedConfig(Array(good.dropFirst())))
        XCTAssertNil(ValidatedConfig(good + [0]))
        for offset in [126, 127] {
            for value in UInt8.min...UInt8.max where value != good[offset] {
                var bad = good
                bad[offset] = value
                XCTAssertNil(ValidatedConfig(bad))
                XCTAssertNil(ValidatedConfig(ConfigBlock(bad)!))
            }
        }
    }

    /// Every edit kind × both bases × every effect × every value: the bytes that change are
    /// computed here from first principles, not from `allowedOffsets`.
    func testEveryEditStaysInBounds() throws {
        var population: [String: Int] = [:]
        for base in [58, 64] {
            let calibration = Fixture.calibration(base)
            for effect in 1...18 {
                let slot = base + 2 * (effect - 1)
                var touched: Set<Int> = []
                func verify(_ kind: String, _ edit: ConfigEdit, _ current: ValidatedConfig, _ allowed: Set<Int>) throws {
                    let result = try edit.result(from: current, calibration: calibration)
                    let diff = changed(current, result)
                    XCTAssertTrue(diff.isSubset(of: allowed), "\(edit) base \(base): \(diff)")
                    XCTAssertNoThrow(try DiffGuard.check(
                        from: current, to: result,
                        allowed: edit.allowedOffsets(current: current, calibration: calibration)))
                    if kind.hasPrefix("lighting") { touched.formUnion(diff) }
                    population[kind, default: 0] += 1
                }

                let running = Fixture.real([10: UInt8(effect)])
                let isReal = FirmwareEffects.adjustable.contains(effect)
                for brightness in 0...4 where isReal {
                    for speed in 0...4 {
                        for color in 0...7 {
                            try verify(
                                "lighting(new effect)",
                                .lighting(effect: effect, brightness: brightness, speed: speed, color: color),
                                Fixture.real, effect == 18 ? [9, 10, slot, slot + 1] : [10, slot, slot + 1])
                            try verify(
                                "lighting(current effect)",
                                .lighting(brightness: brightness, speed: speed, color: color),
                                running, effect == 18 ? [9, slot, slot + 1] : [slot, slot + 1])
                        }
                    }
                }
                XCTAssertEqual(touched.isSuperset(of: [slot, slot + 1]), isReal, "the edits must really change something")
                if effect != 16 { try verify("selfTestToggle", .selfTestToggle, running, [94]) }
                // The most different valid block there is.
                let inverted = ValidatedConfig(running.bytes[..<126].map { ~$0 } + [0x5A, 0xA5])!
                try verify("restore", .restore(inverted), running, Set(0..<126).subtracting([27]))
            }
        }
        print("diff guard population:", population.sorted { $0.key < $1.key })
        XCTAssertEqual(population, [
            "lighting(new effect)": 2 * 16 * 200, "lighting(current effect)": 2 * 16 * 200,
            "selfTestToggle": 2 * 17, "restore": 2 * 18,
        ])
    }

    /// Every value on keyboards that hold every value: that one byte and no other.
    func testSettingsChangeExactlyTheirOwnByte() throws {
        var population = 0
        for (offset, values, edit) in [
            (24, 0...40, ConfigEdit.sleepTimer), (26, 0...1, ConfigEdit.knobMode),
        ] as [(Int, ClosedRange<Int>, (Int) -> ConfigEdit)] {
            for held in UInt8.min...UInt8.max {
                let current = Fixture.real([offset: held])
                for value in values {
                    let result = try edit(value).result(from: current, calibration: nil)
                    XCTAssertEqual(result, Fixture.real([offset: UInt8(value)]))
                    XCTAssertNoThrow(try DiffGuard.check(
                        from: current, to: result, allowed: edit(value).allowedOffsets(current: current, calibration: nil)))
                    population += 1
                }
            }
            for value in Array(-300..<0) + Array(values.upperBound + 1...600) + [.min, .max] {
                XCTAssertThrowsError(try edit(value).result(from: Fixture.real, calibration: nil)) {
                    XCTAssertEqual(($0 as? Hi75Error)?.code, "out_of_range")
                }
            }
        }
        XCTAssertEqual(population, 256 * (41 + 2))
    }

    func testLightingSetsExactlyTheRequestedValues() throws {
        for base in [58, 64] {
            let calibration = Fixture.calibration(base)
            for effect in FirmwareEffects.adjustable {
                let slot = base + 2 * (effect - 1)
                let flag: UInt8 = effect == 18 ? 1 : 0
                let all = try ConfigEdit.lighting(effect: effect, brightness: 2, speed: 1, color: 6)
                    .result(from: Fixture.real, calibration: calibration)
                XCTAssertEqual(all, Fixture.real([9: flag, 10: UInt8(effect), slot: 2, slot + 1: 0x16]))

                // One field at a time: the others keep that slot's values.
                let start = Fixture.real([9: flag, 10: UInt8(effect), slot: 1, slot + 1: 0x35])
                func one(_ edit: ConfigEdit) throws -> ValidatedConfig { try edit.result(from: start, calibration: calibration) }
                XCTAssertEqual(try one(.lighting(brightness: 3)), Fixture.real([9: flag, 10: UInt8(effect), slot: 3, slot + 1: 0x35]))
                XCTAssertEqual(try one(.lighting(speed: 4)), Fixture.real([9: flag, 10: UInt8(effect), slot: 1, slot + 1: 0x45]))
                XCTAssertEqual(try one(.lighting(color: 0)), Fixture.real([9: flag, 10: UInt8(effect), slot: 1, slot + 1: 0x30]))
                XCTAssertEqual(try one(.lighting()), start)
            }
        }
    }

    /// Every effect the keyboard itself can be in, from both states of the flag it keeps in cfg[9].
    func testEveryEffectOfTheFirmwareCycleCanBeSetWithItsFlag() throws {
        XCTAssertEqual(FirmwareEffects.fnCycle.count, 17, "the number in the printed manual")
        XCTAssertEqual(Set(FirmwareEffects.fnCycle).count, 17)
        var population = 0
        for base in [58, 64] {
            for effect in FirmwareEffects.fnCycle {
                for flag: UInt8 in [0, 1] {
                    let current = Fixture.real([9: flag])
                    let expected = Fixture.real([9: effect == 18 ? 1 : 0, 10: UInt8(effect)])
                    let calibration = Fixture.calibration(base)
                    let edit = ConfigEdit.lighting(effect: effect)
                    XCTAssertEqual(try edit.result(from: current, calibration: calibration), expected, "\(effect), flag \(flag)")
                    XCTAssertNoThrow(try DiffGuard.check(
                        from: current, to: expected,
                        allowed: edit.allowedOffsets(current: current, calibration: calibration)), "\(effect), flag \(flag)")
                    // Also when the edit does not name the effect that is running.
                    let running = Fixture.real([9: flag, 10: UInt8(effect)])
                    XCTAssertEqual(try ConfigEdit.lighting().result(from: running, calibration: calibration), expected)
                    population += 1
                }
            }
        }
        XCTAssertEqual(population, 2 * 17 * 2)
    }

    func testOffHasNothingToAdjust() {
        let running = Fixture.real([10: 0])
        for values in [(1, nil, nil), (nil, 1, nil), (nil, nil, 1), (0, 0, 0)] as [(Int?, Int?, Int?)] {
            for (effect, current) in [(0, Fixture.real), (nil, running)] as [(Int?, ValidatedConfig)] {
                let edit = ConfigEdit.lighting(effect: effect, brightness: values.0, speed: values.1, color: values.2)
                XCTAssertThrowsError(try edit.result(from: current, calibration: Fixture.calibration()), "\(edit)") {
                    XCTAssertEqual($0 as? Hi75Error, .effectNotAdjustable(0))
                    XCTAssertEqual(($0 as? Hi75Error)?.code, "effect_not_adjustable")
                }
            }
        }
    }

    /// Every OS mode the keyboard can be in × backups from other modes × every effect. The backup
    /// differs from the keyboard in every byte, and neither of them holds the right flag.
    func testRestoreGivesTheBackupWithTheCurrentOSModeAndTheRightFlag() throws {
        var population = 0
        for backupMode: UInt8 in [0, 1, 2, 3, 9, 255] {
            for effect: UInt8 in 0...20 {
                var bytes = Fixture.real.bytes[..<126].map { ~$0 } + [0x5A, 0xA5]
                bytes[9] = effect == 18 ? 0 : 1
                bytes[10] = effect
                bytes[27] = backupMode
                let edit = ConfigEdit.restore(ValidatedConfig(bytes)!)
                for mode in UInt8.min...UInt8.max {
                    let current = Fixture.real([9: 0xEE, 27: mode])
                    var expected = bytes
                    expected[9] = effect == 18 ? 1 : 0
                    expected[27] = mode
                    let result = try edit.result(from: current, calibration: nil)
                    XCTAssertEqual(result.bytes, expected, "effect \(effect), mode \(backupMode) onto \(mode)")
                    XCTAssertNoThrow(try DiffGuard.check(
                        from: current, to: result, allowed: edit.allowedOffsets(current: current, calibration: nil)))
                    population += 1
                }
            }
        }
        XCTAssertEqual(population, 6 * 21 * 256)
    }

    /// Whatever computed the block: under a restore's offsets another OS mode does not get through.
    func testDiffGuardRefusesARestoreThatChangesTheOSMode() throws {
        let allowed = try ConfigEdit.restore(Fixture.real).allowedOffsets(current: Fixture.real, calibration: nil)
        for from in UInt8.min...UInt8.max {
            for to in UInt8.min...UInt8.max {
                // Another effect as well, which is allowed: only the mode is to blame.
                let current = Fixture.real([27: from])
                let result = Fixture.real([10: 3, 27: to])
                if from == to {
                    XCTAssertNoThrow(try DiffGuard.check(from: current, to: result, allowed: allowed))
                } else {
                    XCTAssertThrowsError(try DiffGuard.check(from: current, to: result, allowed: allowed)) {
                        XCTAssertEqual($0 as? Hi75Error, .editOutOfBounds([27]))
                    }
                }
            }
        }
    }

    func testDiffGuardRejectsEveryStrayOffset() {
        for offset in 0..<126 {
            let result = Fixture.real([offset: ~Fixture.real[offset]])
            XCTAssertNoThrow(try DiffGuard.check(from: Fixture.real, to: result, allowed: [offset]))
            XCTAssertThrowsError(
                try DiffGuard.check(from: Fixture.real, to: result, allowed: Set(0..<128).subtracting([offset]))
            ) { XCTAssertEqual($0 as? Hi75Error, .editOutOfBounds([offset])) }
        }
    }

    // MARK: Calibration

    func testCalibrationValidatesOnCreationAndOnLoad() throws {
        for base in 0...110 where base != 58 && base != 64 {
            XCTAssertThrowsError(try Calibration(evidence: Fixture.evidence(base, faster: nil), measuredAt: ""), "\(base)")
        }
        for maximum in [0, 10, 255] {
            XCTAssertThrowsError(try Calibration(evidence: Fixture.evidence(max: maximum), measuredAt: ""), "\(maximum)")
        }
        let folder = try TemporaryFolder()
        let store = CalibrationStore(url: folder.url.appendingPathComponent("deep/calibration.json"))
        XCTAssertNil(store.load())
        for maximum in 1...9 { // also proves that saving again replaces the file
            let calibration = Fixture.calibration(64, max: maximum)
            try store.save(calibration)
            XCTAssertEqual(store.load(), calibration)
        }
        let good = try String(contentsOf: store.url, encoding: .utf8)
        let maximum = Fixture.evidence(64, max: 9).maxSnapshot
        for (field, damaged) in [
            (": 64", ": 60"), (": 64", ": 58"), (": 9", ": 10"), (": 9", ": 8"), (": true", ": false"),
            ("0xA3", "0x9B"), (maximum, String(maximum.dropLast(2))), ("{", "["),
        ] {
            XCTAssertTrue(good.contains(field), field)
            try good.replacingOccurrences(of: field, with: damaged).write(to: store.url, atomically: true, encoding: .utf8)
            XCTAssertNil(store.load(), damaged)
        }
        // From before the evidence was kept.
        try Data(#"{"slotBase":64,"brightnessMax":9,"measuredAt":"2026-12-26T00:00:00Z","modelID":"0xA3"}"#.utf8)
            .write(to: store.url)
        XCTAssertNil(store.load())
        try good.write(to: store.url, atomically: true, encoding: .utf8) // positive control
        XCTAssertNotNil(store.load())
    }

    private func reason(_ analysis: CalibrationAnalyzer.Analysis, offsets: [Int], line: UInt = #line) {
        guard case .inconclusive(let reason, let changed) = analysis else { return XCTFail("\(analysis)", line: line) }
        XCTAssertFalse(reason.vi.isEmpty, line: line)
        XCTAssertEqual(changed, offsets, line: line)
    }

    func testBrightnessAnalysis() {
        for (base, hypothesis) in [(58, SlotHypothesis.a), (64, .b)] {
            for effect in 1...18 {
                let slot = base + 2 * (effect - 1)
                let before = Fixture.real([10: UInt8(effect), slot: 2])
                for value: UInt8 in [1, 3] {
                    XCTAssertEqual(
                        CalibrationAnalyzer.analyze(before: before, after: Fixture.real([10: UInt8(effect), slot: value])),
                        .brightness(slotBase: hypothesis, change: ByteChange(offset: slot, before: 2, after: value)))
                }
            }
        }
        func analyze(_ after: [Int: UInt8], from before: [Int: UInt8] = [:]) -> CalibrationAnalyzer.Analysis {
            CalibrationAnalyzer.analyze(
                before: Fixture.real(before), after: Fixture.real(before.merging(after) { $1 }))
        }
        // The dump runs effect 8: slot 72 under base 58, 78 under base 64.
        reason(analyze([:]), offsets: [])
        reason(analyze([78: 3, 72: 1]), offsets: [72, 78])
        reason(analyze([78: 2]), offsets: [78])
        reason(analyze([74: 3]), offsets: [74])
        reason(analyze([73: 0x38]), offsets: [73])
        reason(analyze([10: 9]), offsets: [10])
        reason(analyze([58: 3], from: [10: 0]), offsets: [58])
        reason(analyze([94: 3], from: [10: 19]), offsets: [94])
        // 0xFF → 0x00 is not one step.
        reason(analyze([78: 0], from: [78: 0xFF]), offsets: [78])
    }

    func testSpeedAnalysis() {
        for (base, hypothesis) in [(58, SlotHypothesis.a), (64, .b)] {
            let offset = base + 15
            let before = Fixture.real([offset: 0x27])
            for (value, faster): (UInt8, Bool) in [(0x37, true), (0x17, false)] {
                XCTAssertEqual(
                    CalibrationAnalyzer.analyzeSpeed(before: before, after: Fixture.real([offset: value])),
                    .speed(slotBase: hypothesis, fasterIsHigher: faster, change: ByteChange(offset: offset, before: 0x27, after: value)))
            }
            for value: UInt8 in [0x47, 0x28, 0x36] { // two steps; colour only; both nibbles
                reason(CalibrationAnalyzer.analyzeSpeed(before: before, after: Fixture.real([offset: value])), offsets: [offset])
            }
        }
        reason(CalibrationAnalyzer.analyzeSpeed(before: Fixture.real, after: Fixture.real([78: 3])), offsets: [78])
    }
}
