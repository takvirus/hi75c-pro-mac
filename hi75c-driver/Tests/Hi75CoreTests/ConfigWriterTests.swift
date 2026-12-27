import XCTest

@testable import Hi75Core

final class ConfigWriterTests: XCTestCase {
    private var folder: TemporaryFolder!
    private let edit = ConfigEdit.lighting(effect: 5, brightness: 2)
    private let target = Fixture.real([10: 5, 66: 2])

    override func setUpWithError() throws { folder = try TemporaryFolder() }
    override func tearDown() { folder = nil }

    private func writer(_ keyboard: MockKeyboard, calibration: Calibration? = Fixture.calibration()) -> ConfigWriter {
        ConfigWriter(
            transport: keyboard, calibration: calibration, backupRoot: folder.url.appendingPathComponent("backups"),
            now: { Fixture.date }, sleep: keyboard.sleep, criticalSection: .unguarded)
    }

    private struct UnexpectedSuccess: Error {}

    private func failure(_ keyboard: MockKeyboard, line: UInt = #line) throws -> WriteFailure {
        do {
            let outcome = try writer(keyboard).apply(edit)
            XCTFail("unexpected \(outcome)", line: line)
        } catch Hi75Error.writeVerificationFailed(let failure) { return failure }
        throw UnexpectedSuccess()
    }

    private let beforeWrite: [MockKeyboard.Call] = [.read(.model), .read(.config)]
    private func attempt(_ block: ValidatedConfig) -> [MockKeyboard.Call] {
        [.write(block.bytes), .sleep(0.120), .read(.config)]
    }
    private let retry: [MockKeyboard.Call] = [.sleep(0.250), .read(.config)]

    // MARK: Success

    func testHappyPath() throws {
        let keyboard = MockKeyboard()
        guard case .written(let config, let id) = try writer(keyboard).apply(edit) else { return XCTFail("not written") }
        XCTAssertEqual(config, target)
        XCTAssertEqual(keyboard.config, target.bytes)
        XCTAssertEqual(keyboard.calls, beforeWrite + attempt(target))

        let backups = Backup.list(root: folder.url.appendingPathComponent("backups"))
        XCTAssertEqual(backups.map(\.id), [id])
        XCTAssertEqual(backups[0].config, Fixture.real.block)
        XCTAssertEqual(backups[0].meta.reasonCode, "before_lighting")
        XCTAssertEqual(backups[0].meta.reasonText.vi, "Trước khi chỉnh đèn")
        XCTAssertEqual(backups[0].meta.modelID, "0xA3")
        XCTAssertEqual(backups[0].meta.files, ["config.bin": .init(bytes: 128, sha256: Hex.sha256(Fixture.real.bytes))])
    }

    func testUnchangedEditWritesNothing() throws {
        let keyboard = MockKeyboard()
        for edit in [ConfigEdit.lighting(), .lighting(effect: 8, speed: 3, color: 7), .restore(Fixture.real)] {
            XCTAssertEqual(try writer(keyboard).apply(edit), .unchanged(Fixture.real))
        }
        XCTAssertEqual(keyboard.calls, beforeWrite + beforeWrite + beforeWrite)
        XCTAssertEqual(Backup.list(root: folder.url.appendingPathComponent("backups")), [])
    }

    func testOneLateReadBackIsRetriedNotUndone() throws {
        let keyboard = MockKeyboard()
        keyboard.readFailuresAfterWrite = 1
        XCTAssertEqual(try writer(keyboard).apply(edit).config, target)
        XCTAssertEqual(keyboard.calls, beforeWrite + attempt(target) + retry)
    }

    // MARK: Failed verification

    func testIgnoredWriteIsReportedAndOriginalWrittenBack() throws {
        let keyboard = MockKeyboard()
        keyboard.ignoresWrites = true
        let failure = try failure(keyboard)
        XCTAssertTrue(failure.restoredOriginal)
        XCTAssertEqual(failure.differences, [
            ByteChange(offset: 10, before: 5, after: 8), ByteChange(offset: 66, before: 2, after: 4),
        ])
        XCTAssertNil(failure.cause)
        XCTAssertEqual(keyboard.calls, beforeWrite + attempt(target) + retry + attempt(Fixture.real))
        let text = Hi75Error.writeVerificationFailed(failure).vi
        XCTAssertTrue(text.contains("cfg[10] cần 0x05, đọc lại được 0x08"), text)
        XCTAssertTrue(text.contains("Đã trả bàn phím về cấu hình ngay trước lần ghi này (bản sao lưu \(failure.backupID))"), text)
    }

    func testCorruptedWriteIsUndone() throws {
        let keyboard = MockKeyboard()
        keyboard.writesToCorrupt = 1
        let failure = try failure(keyboard)
        XCTAssertTrue(failure.restoredOriginal)
        XCTAssertEqual(failure.differences, [ByteChange(offset: 30, before: 3, after: 2)])
        XCTAssertEqual(keyboard.calls, beforeWrite + attempt(target) + retry + attempt(Fixture.real))
        XCTAssertEqual(keyboard.config, Fixture.real.bytes)
    }

    /// The self-test does not want the pre-write block back when its restoring write fails.
    func testFallbackReplacesTheOriginalInTheUndo() throws {
        let keyboard = MockKeyboard(Fixture.real([94: 3]))
        keyboard.readFailuresAfterWrite = 2
        XCTAssertThrowsError(try writer(keyboard).apply(.restore(Fixture.real), fallback: Fixture.real))
        XCTAssertEqual(keyboard.writes, [Fixture.real.bytes, Fixture.real.bytes])
    }

    // MARK: Restore keeps the OS mode

    private let modes: [UInt8] = [0, 1, 2, 3, 9]

    /// (keyboard, backup, what a restore must send) for every pair of different modes. The backups
    /// hold effect 18 without its flag, as app 0.3.0 left it.
    private var restores: [(before: ValidatedConfig, backup: ValidatedConfig, sent: ValidatedConfig)] {
        modes.flatMap { now in
            modes.filter { $0 != now }.map { then in
                (Fixture.real([10: 3, 78: 1, 27: now]), Fixture.real([9: 0, 10: 18, 27: then]),
                    Fixture.real([9: 1, 10: 18, 27: now]))
            }
        }
    }

    func testRestoreFromAnotherOSModeLeavesTheModeAlone() throws {
        for (before, backup, sent) in restores {
            let keyboard = MockKeyboard(before)
            guard case .written(let config, let id) = try writer(keyboard).apply(.restore(backup)) else {
                return XCTFail("not written")
            }
            XCTAssertEqual(config, sent)
            XCTAssertEqual(keyboard.config, sent.bytes)
            XCTAssertEqual(keyboard.config[27], before[27])
            XCTAssertEqual(keyboard.calls, beforeWrite + attempt(sent), "verified by the first read-back")
            let made = Backup.list(root: folder.url.appendingPathComponent("backups")).filter { $0.id == id }
            XCTAssertEqual(made.map(\.config.bytes), [before.bytes], "the backup keeps the block as it was")
        }
        XCTAssertEqual(restores.count, 20)
    }

    /// The read-back is compared with what was sent, not with the backup, and neither what was
    /// there before nor a fallback brings another mode in.
    func testFailedRestoreIsUndoneInTheSameOSMode() throws {
        for (before, backup, sent) in restores {
            for (fallback, undo) in [(nil, before), (backup, sent)] as [(ValidatedConfig?, ValidatedConfig)] {
                let keyboard = MockKeyboard(before)
                keyboard.writesToCorrupt = 1
                keyboard.corruptOffset = 27
                XCTAssertThrowsError(try writer(keyboard).apply(.restore(backup), fallback: fallback)) {
                    guard case .writeVerificationFailed(let failure) = $0 as? Hi75Error else { return XCTFail("\($0)") }
                    XCTAssertEqual(failure.differences, [ByteChange(offset: 27, before: before[27], after: before[27] ^ 1)])
                    XCTAssertEqual(failure.restoredOriginal, fallback == nil)
                }
                XCTAssertEqual(keyboard.writes, [sent.bytes, undo.bytes])
                XCTAssertEqual(keyboard.config, undo.bytes)
            }
        }
    }

    func testRestoreThatWouldChangeTheOSModeIsNotSent() {
        for (before, backup, _) in restores {
            let keyboard = MockKeyboard(before)
            var broken = writer(keyboard)
            broken.compute = { _, _, _ in backup } // what a restore was until 0.3.3
            XCTAssertThrowsError(try broken.apply(.restore(backup))) {
                XCTAssertEqual($0 as? Hi75Error, .editOutOfBounds([27]))
            }
            XCTAssertEqual(keyboard.calls, beforeWrite)
        }
        XCTAssertEqual(Backup.list(root: folder.url.appendingPathComponent("backups")), [])
    }

    /// Every one of the 128 bytes is compared, the trailer included.
    func testCorruptionOfAnyByteIsNoticed() throws {
        for offset in 0..<128 {
            let keyboard = MockKeyboard()
            keyboard.writesToCorrupt = 1
            keyboard.corruptOffset = offset
            let failure = try failure(keyboard)
            XCTAssertEqual(failure.differences.map(\.offset), [offset])
            XCTAssertEqual(keyboard.config, Fixture.real.bytes)
        }
    }

    func testPersistentCorruptionIsNotCalledRestored() throws {
        let keyboard = MockKeyboard()
        keyboard.writesToCorrupt = .max
        let failure = try failure(keyboard)
        XCTAssertFalse(failure.restoredOriginal)
        // The original is written back once, not in a loop.
        XCTAssertEqual(keyboard.calls, beforeWrite + attempt(target) + retry + attempt(Fixture.real))
        let text = Hi75Error.writeVerificationFailed(failure).vi
        XCTAssertTrue(text.contains("KHÔNG xác nhận được"), text)
        XCTAssertTrue(text.contains("cấu hình ngay trước lần ghi này"), text)
        XCTAssertTrue(text.contains(failure.backupID), text)
    }

    func testUnreadableKeyboardAfterWrite() throws {
        let twice = MockKeyboard()
        twice.readFailuresAfterWrite = 2
        let recovered = try failure(twice)
        XCTAssertTrue(recovered.restoredOriginal)
        XCTAssertEqual(recovered.differences, [])
        XCTAssertTrue(try XCTUnwrap(recovered.cause).vi.contains("LIBUSB_ERROR_TIMEOUT"))
        XCTAssertEqual(twice.config, Fixture.real.bytes)

        let forever = MockKeyboard()
        forever.readFailuresAfterWrite = .max
        XCTAssertFalse(try failure(forever).restoredOriginal)
        XCTAssertEqual(forever.calls, beforeWrite + attempt(target) + retry + attempt(Fixture.real))
    }

    /// One failed transfer, or a pulled cable, at every point of the sequence: the outcome
    /// reported must match what the keyboard really holds.
    func testFailureAtEveryTransfer() throws {
        var outcomes: [String] = []
        for unplugged in [false, true] {
            for n in 1...7 {
                let keyboard = MockKeyboard()
                if unplugged { keyboard.unpluggedFromTransfer = n } else { keyboard.failingTransfer = n }
                do {
                    _ = try writer(keyboard).apply(edit)
                    XCTAssertEqual(keyboard.config, target.bytes)
                    outcomes.append("ok")
                } catch Hi75Error.writeVerificationFailed(let failure) {
                    if failure.restoredOriginal { XCTAssertEqual(keyboard.config, Fixture.real.bytes) }
                    XCTAssertLessThanOrEqual(keyboard.writes.count, 2)
                    outcomes.append(failure.restoredOriginal ? "restored" : "unknown")
                } catch {
                    XCTAssertEqual(keyboard.writes, [])
                    outcomes.append("before write")
                }
            }
        }
        XCTAssertEqual(outcomes, [
            // model read, config read, write, read-back, then transfers a success never reaches
            "before write", "before write", "restored", "ok", "ok", "ok", "ok",
            "before write", "before write", "unknown", "unknown", "ok", "ok", "ok",
        ])
    }

    // MARK: Refusals, all with zero writes

    private func assertRefused(
        _ edit: ConfigEdit, _ expected: Hi75Error, on keyboard: MockKeyboard = MockKeyboard(),
        calibration: Calibration? = Fixture.calibration(), line: UInt = #line
    ) {
        XCTAssertThrowsError(try writer(keyboard, calibration: calibration).apply(edit), line: line) {
            XCTAssertEqual($0 as? Hi75Error, expected, line: line)
        }
        XCTAssertEqual(keyboard.writes, [], line: line)
        XCTAssertEqual(Backup.list(root: folder.url.appendingPathComponent("backups")), [], line: line)
    }

    func testUnwritableBackupFolderMeansNoWrite() throws {
        // A file where the folder should be.
        try Data().write(to: folder.url.appendingPathComponent("backups"))
        let keyboard = MockKeyboard()
        XCTAssertThrowsError(try writer(keyboard).apply(edit)) {
            XCTAssertEqual(($0 as? Hi75Error)?.code, "file_error")
        }
        XCTAssertEqual(keyboard.calls, beforeWrite)
    }

    func testBrokenEditIsStoppedByTheDiffGuard() {
        let keyboard = MockKeyboard()
        var broken = writer(keyboard)
        broken.compute = { edit, current, calibration in
            var bytes = try edit.result(from: current, calibration: calibration).bytes
            bytes[3] ^= 0x01
            return ValidatedConfig(bytes)!
        }
        for edit in [edit, .selfTestToggle, .sleepTimer(4), .knobMode(0)] {
            XCTAssertThrowsError(try broken.apply(edit)) { XCTAssertEqual($0 as? Hi75Error, .editOutOfBounds([3])) }
        }
        XCTAssertEqual(keyboard.writes, [])
        XCTAssertEqual(keyboard.calls, beforeWrite + beforeWrite + beforeWrite + beforeWrite)
    }

    func testOutOfRangeValuesAreRefused() {
        let bad = [Int.min, -1, 256, 257, 1000, .max]
        for maximum in [4, 9] {
            let calibration = Fixture.calibration(max: maximum)
            for value in bad + [19, 20] {
                assertRefused(.lighting(effect: value), .outOfRange(field: Strings.effectField, value: value, allowed: FirmwareEffects.fnCycle), calibration: calibration)
            }
            for value in bad + [maximum + 1] {
                assertRefused(.lighting(brightness: value), .outOfRange(field: Strings.brightnessField, value: value, allowed: Array(0...maximum)), calibration: calibration)
            }
            for value in bad + [5, 15, 16] {
                assertRefused(.lighting(speed: value), .outOfRange(field: Strings.speedField, value: value, allowed: Array(0...4)), calibration: calibration)
            }
            for value in bad + [8, 15, 16] {
                assertRefused(.lighting(color: value), .outOfRange(field: Strings.colourField, value: value, allowed: Array(0...7)), calibration: calibration)
            }
        }
    }

    /// Every number the keyboard could be asked for, and more: only what the firmware has gets out.
    func testAnEffectCanBeChosenIfAndOnlyIfTheFirmwareHasIt() throws {
        var accepted: [Int] = []
        var refused = 0
        for id in -1...300 {
            let keyboard = MockKeyboard(Fixture.real([10: 14]))
            do {
                _ = try writer(keyboard).apply(.lighting(effect: id))
                XCTAssertEqual(keyboard.writes, [Fixture.real([9: id == 18 ? 1 : 0, 10: UInt8(id)]).bytes], "\(id)")
                accepted.append(id)
            } catch {
                XCTAssertEqual(
                    error as? Hi75Error, .outOfRange(field: Strings.effectField, value: id, allowed: FirmwareEffects.fnCycle), "\(id)")
                XCTAssertEqual(keyboard.calls, beforeWrite, "\(id)")
                refused += 1
            }
        }
        XCTAssertEqual(accepted, FirmwareEffects.fnCycle)
        XCTAssertEqual(refused, 302 - 17)
        // Spelled out once, so that a wrong list cannot agree with itself.
        XCTAssertEqual(accepted, Array(0...8) + Array(10...13) + Array(15...18))
    }

    /// The keyboard can be on a number that is no effect. Its values mean nothing then, but every
    /// real effect can be chosen from there, with the usual flag.
    func testFromAnEffectThatDoesNotExistOnlyChoosingARealOneWorks() throws {
        let missing = (0...20).filter { !FirmwareEffects.fnCycle.contains($0) }
        XCTAssertEqual(missing, [9, 14, 19, 20])
        for id in missing + [255] {
            for flag: UInt8 in [0, 1] {
                let current = Fixture.real([9: flag, 10: UInt8(id)])
                for edit: ConfigEdit in [
                    .lighting(brightness: 1), .lighting(speed: 1), .lighting(color: 1),
                    .lighting(brightness: 1, speed: 1, color: 1),
                ] {
                    let keyboard = MockKeyboard(current)
                    XCTAssertThrowsError(try writer(keyboard).apply(edit), "\(id) \(edit)") {
                        XCTAssertEqual($0 as? Hi75Error, .effectNotAdjustable(id))
                    }
                    XCTAssertEqual(keyboard.writes, [])
                }
                for effect in FirmwareEffects.fnCycle {
                    let keyboard = MockKeyboard(current)
                    XCTAssertNoThrow(try writer(keyboard).apply(.lighting(effect: effect)), "\(id) → \(effect)")
                    XCTAssertEqual(
                        keyboard.config, Fixture.real([9: effect == 18 ? 1 : 0, 10: UInt8(effect)]).bytes, "\(id) → \(effect)")
                }
            }
        }
    }

    func testRefusedEffectsAreExplainedWithTheRealList() {
        func text(_ error: Hi75Error) -> String { error.vi }
        XCTAssertEqual(
            text(.outOfRange(field: Strings.effectField, value: 14, allowed: ConfigEdit.selectableEffects)),
            "Giá trị hiệu ứng 14 không hợp lệ, chỉ nhận 0-8, 10-13, 15-18.")
        XCTAssertEqual(
            text(.outOfRange(field: Strings.speedField, value: 5, allowed: Array(0...4))),
            "Giá trị tốc độ 5 không hợp lệ, cần từ 0 đến 4.")
        XCTAssertEqual(
            text(.effectNotAdjustable(14)),
            "Hiệu ứng 14 không chỉnh được, chỉ chỉnh được hiệu ứng 1-8, 10-13, 15-18. Hãy chọn một hiệu ứng khác.")
        XCTAssertEqual(NumberRuns.text([3, 5, 6]), "3, 5-6")
        XCTAssertTrue(Command.helpText.vi.contains("--effect <số>         0-8, 10-13, 15-18; 0 là tắt đèn\n"))
    }

    /// The page's reads get a second try when the trailer is bad. The write path must not.
    func testABadTrailerRefusesTheWriteAtTheFirstRead() {
        for edit in [edit, .selfTestToggle, .restore(Fixture.real([10: 1]))] {
            let keyboard = MockKeyboard()
            keyboard.readsWithoutTrailer = 1 // a second read would be good
            assertRefused(edit, .badTrailer([0, 0]), on: keyboard)
            XCTAssertEqual(keyboard.calls, beforeWrite)
        }
    }

    func testEditsThatDoNotApplyAreRefused() {
        assertRefused(edit, .notCalibrated, calibration: nil)
        for effect: UInt8 in [0, 9, 14, 19, 20, 255] {
            let keyboard = MockKeyboard(Fixture.real([10: effect]))
            assertRefused(.lighting(brightness: 1), .effectNotAdjustable(Int(effect)), on: keyboard)
        }
        for effect: UInt8 in [16, 19] {
            let keyboard = MockKeyboard(Fixture.real([10: effect]))
            assertRefused(.selfTestToggle, .selfTestNotApplicable(Strings.selfTestByteInUse(effect)), on: keyboard)
        }
        assertRefused(.selfTestToggle, .selfTestNotApplicable(Strings.selfTestByteDiffers(offset: 94, 3)), on: MockKeyboard(Fixture.real([94: 3])))
    }

    func testWrongModelOrBadBlockIsNeverWritten() {
        let other = MockKeyboard()
        other.modelID = 0x9B
        for edit in [edit, .selfTestToggle, .restore(Fixture.real([10: 1]))] {
            assertRefused(edit, .wrongModel(0x9B), on: other)
        }
        XCTAssertEqual(other.calls, Array(repeating: .read(.model), count: 3))

        let damaged = MockKeyboard()
        damaged.config[126] = 0
        for edit in [edit, .selfTestToggle, .restore(Fixture.real)] {
            assertRefused(edit, .badTrailer([0, 0xA5]), on: damaged)
        }
    }
}
