import XCTest

@testable import Hi75Core

final class WriteCLITests: XCTestCase {
    private func harness(_ keyboard: MockKeyboard = MockKeyboard()) throws -> Harness {
        let harness = try Harness()
        harness.keyboard = keyboard
        harness.devices = [.wired]
        return harness
    }

    // MARK: selftest-write

    func testSelfTestEndsByteIdentical() throws {
        let keyboard = MockKeyboard()
        let harness = try harness(keyboard)
        XCTAssertEqual(harness.run("selftest-write"), 0, harness.errors.joined())
        XCTAssertEqual(Hex.sha256(keyboard.config), Hex.sha256(Fixture.real.bytes))
        XCTAssertEqual(keyboard.writes, [Fixture.real([94: 3]).bytes, Fixture.real.bytes])
        XCTAssertEqual(harness.output.filter { $0.contains("cfg[") }, ["Đã ghi và đọc lại đúng: cfg[94] 0x04 → 0x03"])
        XCTAssertEqual(harness.output.filter { $0.contains(Hex.sha256(Fixture.real.bytes)) }.count, 2)
        XCTAssertTrue(harness.text.contains("ĐẠT"))
        XCTAssertEqual(harness.errors, [])
    }

    /// The backup taken before the restoring write holds the test byte. It must not look like
    /// something to go back to, and the one that does hold the user's settings must.
    func testSelfTestLabelsTheBackupOfItsOwnTestState() throws {
        let harness = try harness()
        XCTAssertEqual(harness.run("selftest-write"), 0, harness.errors.joined())

        let backups = Backup.list(root: harness.directory.appendingPathComponent("backups"))
        XCTAssertEqual(backups.count, 2)
        let flagged = backups.filter { $0.meta.selfTestState == true }
        XCTAssertEqual(flagged.map(\.config), [Fixture.real([94: 3]).block])
        XCTAssertEqual(flagged.map(\.meta.reasonText.vi), ["Tự kiểm tra ghi: trạng thái thử, không cần khôi phục"])
        let others = backups.filter { $0.meta.selfTestState == false }
        XCTAssertEqual(others.map(\.config), [Fixture.real.block])
        XCTAssertEqual(others.map(\.meta.reasonText.vi), ["Trước khi tự kiểm tra ghi"])

        // And the page is told.
        harness.output = []
        XCTAssertEqual(harness.run("api", "listBackups"), 0)
        let reply = try JSONDecoder().decode(BackupListReply.self, from: Data(harness.output.joined().utf8)).backups
        XCTAssertEqual(reply.filter(\.selfTestState).map(\.id), flagged.map(\.id))
        XCTAssertEqual(reply.count, 2)
    }

    /// Every retry of the restore backs up a state of the test's making too.
    func testEveryRestoreAttemptOfTheSelfTestIsLabelled() throws {
        let keyboard = MockKeyboard()
        let harness = try harness(keyboard)
        harness.onSleep = { if keyboard.writes.count == 1 { keyboard.writesToCorrupt = .max } }
        XCTAssertEqual(harness.run("selftest-write"), 4)
        let backups = Backup.list(root: harness.directory.appendingPathComponent("backups"))
        XCTAssertEqual(backups.count, 4, "the toggle and three attempts")
        XCTAssertEqual(backups.filter { $0.meta.selfTestState != true }.map(\.config), [Fixture.real.block])
    }

    func testSelfTestOnAKeyboardThatIgnoresWrites() throws {
        let keyboard = MockKeyboard()
        keyboard.ignoresWrites = true
        let harness = try harness(keyboard)
        XCTAssertEqual(harness.run("selftest-write"), 4)
        XCTAssertFalse(harness.text.contains("ĐẠT"))
        XCTAssertTrue(harness.errors.joined().contains("KHÔNG đạt"))
        XCTAssertTrue(harness.errors.joined().contains("bàn phím đang giữ đúng cấu hình ban đầu"))
        XCTAssertEqual(keyboard.config, Fixture.real.bytes)
    }

    /// The restoring write fails for good: the message must name what is really on the keyboard
    /// and the backup that holds the initial block.
    func testSelfTestSaysWhatStateTheKeyboardIsIn() throws {
        let keyboard = MockKeyboard()
        let harness = try harness(keyboard)
        harness.onSleep = { if keyboard.writes.count == 1 { keyboard.ignoresWrites = true } }
        XCTAssertEqual(harness.run("selftest-write"), 4)
        let error = harness.errors.joined()
        XCTAssertTrue(error.contains("KHÁC ban đầu ở 1 byte: cfg[94] ban đầu 0x04, hiện là 0x03"), error)
        let root = harness.directory.appendingPathComponent("backups")
        let initial = try XCTUnwrap(Backup.list(root: root).last)
        XCTAssertEqual(initial.config, Fixture.real.block)
        assertOnlyRecovery(error, is: initial.id)

        let unplugged = MockKeyboard()
        unplugged.unpluggedFromTransfer = 6 // right after the first write
        let second = try self.harness(unplugged)
        XCTAssertEqual(second.run("selftest-write"), 4)
        XCTAssertTrue(second.errors.joined().contains("KHÔNG đọc lại được bàn phím"))
        let backup = try XCTUnwrap(Backup.list(root: second.directory.appendingPathComponent("backups")).first)
        assertOnlyRecovery(second.errors.joined(), is: backup.id)
    }

    /// Backups made while restoring hold the toggled block; naming one would be a trap.
    private func assertOnlyRecovery(_ error: String, is id: String, line: UInt = #line) {
        XCTAssertTrue(error.hasSuffix("Để trả về ban đầu: hi75ctl restore \(id)"), error, line: line)
        XCTAssertEqual(error.components(separatedBy: "hi75ctl restore").count, 2, error, line: line)
        XCTAssertEqual(error.components(separatedBy: id).count, 2, "another backup is named: \(error)", line: line)
        XCTAssertFalse(error.contains("Đã trả bàn phím về"), error, line: line)
    }

    /// Reviewer's probe A: every write after the toggle arrives damaged.
    func testSelfTestWhenEveryRestoringWriteIsCorrupted() throws {
        let keyboard = MockKeyboard()
        let harness = try harness(keyboard)
        harness.onSleep = { if keyboard.writes.count == 1 { keyboard.writesToCorrupt = .max } }
        XCTAssertEqual(harness.run("selftest-write"), 4)
        XCTAssertTrue(keyboard.writes.dropFirst().allSatisfy { $0 == Fixture.real.bytes }, "only the initial block is sent")
        XCTAssertEqual(keyboard.writes.count, 7, "three attempts, two writes each")

        let backups = Backup.list(root: harness.directory.appendingPathComponent("backups"))
        XCTAssertGreaterThan(backups.count, 1)
        let initial = try XCTUnwrap(backups.last)
        XCTAssertEqual(initial.config, Fixture.real.block)
        let error = harness.errors.joined()
        assertOnlyRecovery(error, is: initial.id)
        XCTAssertTrue(error.contains("KHÁC ban đầu ở 1 byte: cfg[30] ban đầu 0x03, hiện là 0x02"), error)
        XCTAssertFalse(harness.text.contains("ĐẠT"))
    }

    /// Reviewer's probe B: the restoring write lands, but the next two reads fail.
    func testSelfTestWhenTheRestoreLandsButCannotBeReadBack() throws {
        for failures in 1...4 {
            let keyboard = MockKeyboard()
            let harness = try harness(keyboard)
            var isArmed = true
            harness.onSleep = {
                guard isArmed, keyboard.writes.count == 2 else { return }
                isArmed = false
                keyboard.readFailuresAfterWrite = failures
            }
            XCTAssertEqual(harness.run("selftest-write"), 0, "\(failures): \(harness.errors)")
            XCTAssertFalse(isArmed)
            XCTAssertEqual(keyboard.config, Fixture.real.bytes)
            XCTAssertEqual(keyboard.writes.first, Fixture.real([94: 3]).bytes)
            XCTAssertTrue(keyboard.writes.dropFirst().allSatisfy { $0 == Fixture.real.bytes }, "the toggled block was sent again")
            XCTAssertTrue(harness.text.contains("ĐẠT"))
        }
    }

    /// The toggle and its undo both arrive damaged, then the restore works: a failed test, but the
    /// message must not claim that the keyboard is still wrong.
    func testSelfTestRepairsAFailedToggle() throws {
        let keyboard = MockKeyboard()
        keyboard.writesToCorrupt = 2
        let harness = try harness(keyboard)
        XCTAssertEqual(harness.run("selftest-write"), 4)
        XCTAssertEqual(keyboard.config, Fixture.real.bytes)
        let error = harness.errors.joined()
        XCTAssertTrue(error.contains("bàn phím đang giữ đúng cấu hình ban đầu"), error)
        XCTAssertFalse(error.contains("KHÔNG xác nhận"), error)
        XCTAssertFalse(error.contains("hi75ctl restore"), error)
    }

    /// One attempt is not enough here: the first restoring write and its repeat both arrive damaged.
    func testSelfTestTriesTheRestoreAgain() throws {
        let keyboard = MockKeyboard()
        let harness = try harness(keyboard)
        harness.onSleep = { if keyboard.writes.count == 1 { keyboard.writesToCorrupt = 2 } }
        XCTAssertEqual(harness.run("selftest-write"), 0, harness.errors.joined())
        XCTAssertEqual(keyboard.config, Fixture.real.bytes)
        XCTAssertEqual(keyboard.writes.count, 4)
        XCTAssertTrue(harness.sleeps.contains(0.5))
    }

    /// The user presses Fn + Q between the two writes. The restore keeps the new mode, so the final
    /// block is not the initial one. That is reported, not passed over: the test cannot tell a key
    /// press from a byte its own writes damaged.
    func testSelfTestKeepsAnOSModeChangedMeanwhileAndReportsIt() throws {
        for restoreIsDamaged in [false, true] {
            let keyboard = MockKeyboard()
            let harness = try harness(keyboard)
            keyboard.onTransfer = {
                // 1-2 the initial read, 3-6 the toggle and its read-back.
                guard keyboard.transferCount == 7 else { return }
                keyboard.config[27] = 1
                keyboard.writesToCorrupt = restoreIsDamaged ? 1 : 0
            }
            XCTAssertEqual(harness.run("selftest-write"), 4)
            let restored = Fixture.real([27: 1]).bytes
            XCTAssertEqual(keyboard.writes, [Fixture.real([94: 3]).bytes, restored] + (restoreIsDamaged ? [restored] : []))
            XCTAssertEqual(keyboard.config, restored)
            let error = harness.errors.joined()
            XCTAssertTrue(error.contains("KHÁC ban đầu ở 1 byte: cfg[27] ban đầu 0x03, hiện là 0x01"), error)
        }
    }

    // MARK: Nothing may cut a write sequence short

    func testSelfTestSurvivesAClosedOutput() throws {
        struct ClosedPipe: Error {}
        let keyboard = MockKeyboard()
        let harness = try harness(keyboard)
        harness.outputError = ClosedPipe()
        XCTAssertEqual(harness.run("selftest-write"), 0)
        XCTAssertEqual(keyboard.writes.count, 2)
        XCTAssertEqual(keyboard.config, Fixture.real.bytes)
        XCTAssertEqual(harness.output, [])
    }

    func testSelfTestPrintsNothingBetweenFirstWriteAndFinalRead() throws {
        for corrupted in [0, 2, Int.max] {
            let keyboard = MockKeyboard()
            let harness = try harness(keyboard)
            harness.onSleep = { if keyboard.writes.count == 1 { keyboard.writesToCorrupt = corrupted } }
            _ = harness.run("selftest-write")
            let firstWrite = try XCTUnwrap(keyboard.calls.firstIndex { if case .write = $0 { return true } else { return false } })
            let lastTransfer = try XCTUnwrap(keyboard.calls.lastIndex(where: \.isTransfer))
            XCTAssertEqual(keyboard.calls[lastTransfer], .read(.config))
            let printed = keyboard.calls.indices.filter { if case .output = keyboard.calls[$0] { return true } else { return false } }
            XCTAssertEqual(printed.count, harness.output.count + harness.errors.count)
            XCTAssertGreaterThan(printed.count, 1, "control: the log does see output")
            XCTAssertEqual(printed.filter { (firstWrite...lastTransfer).contains($0) }, [])
        }
    }

    /// For every command that can write. In the self-test one section spans everything from the
    /// first write to the final read.
    func testEveryWriteHappensInsideACriticalSection() throws {
        let set = #"{"effectId":5,"brightness":1}"#
        for command in [["selftest-write"], ["set", "--effect", "5"], ["restore", "saved"], ["api", "setLighting", set],
            ["api", "restoreBackup", #"{"id":"saved"}"#], ["keyboard-set", "--sleep", "4"], ["keyboard-set", "--knob", "1"],
            ["palette-set", "--effect", "1", "--slot", "0", "--rgb", "102030"], ["palette-restore", "saved"],
            ["api", "setPaletteColour", #"{"effectId":5,"slot":3,"rgb":"00ff80"}"#],
            ["api", "resetPaletteColour", #"{"effectId":1,"slot":0}"#], ["api", "restorePalette"]] {
            let keyboard = MockKeyboard()
            let harness = try harness(keyboard)
            XCTAssertEqual(harness.run("api", "calibrationSave", Fixture.json(Fixture.evidence())), 0)
            let backups = harness.directory.appendingPathComponent("backups")
            let made = try Backup.write(
                modelID: 0xA3, config: Fixture.real([10: 2]).block, palette: Fixture.realPalette([21: 1]), label: BackupLabel(reason: .manual), root: backups, date: Fixture.date)
            try FileManager.default.moveItem(at: made, to: backups.appendingPathComponent("saved"))

            // Something for a reset and a restore to change.
            keyboard.palette = Fixture.realPalette([21: 9])
            try OriginalPalette.keep(Fixture.validatedPalette(), in: harness.directory)

            var depth = 0
            var sections = 0
            var transfersInside = 0
            harness.criticalSection = CriticalSection { work in
                if depth == 0 { sections += 1 }
                depth += 1
                work()
                depth -= 1
            }
            var hasWritten = false
            keyboard.onTransfer = {
                hasWritten = hasWritten || !keyboard.writes.isEmpty || !keyboard.paletteWrites.isEmpty
                if hasWritten { XCTAssertGreaterThan(depth, 0, "\(command)") }
                transfersInside += depth > 0 ? 1 : 0
            }
            XCTAssertEqual(harness.run(command), 0, "\(command) \(harness.errors)")
            XCTAssertTrue(hasWritten)
            XCTAssertGreaterThan(transfersInside, 0)
            XCTAssertEqual(sections, command.contains("setPaletteColour") ? 2 : 1, "\(command)") // two writes, each whole
        }
    }

    func testSelfTestRefusesWithoutWriting() throws {
        for config in [Fixture.real([94: 2]), Fixture.real([10: 16]), Fixture.real([10: 19])] {
            let keyboard = MockKeyboard(config)
            XCTAssertEqual(try harness(keyboard).run("selftest-write"), 4)
            XCTAssertEqual(keyboard.writes, [])
        }
        let other = MockKeyboard()
        other.modelID = 0x9B
        XCTAssertEqual(try harness(other).run("selftest-write"), 3)
        XCTAssertEqual(other.calls.filter(\.isTransfer), [.read(.model)])
    }

    // MARK: Other commands

    func testCalibrateSetBackupsRestore() throws {
        let keyboard = MockKeyboard()
        let harness = try harness(keyboard)
        XCTAssertEqual(harness.run("set", "--effect", "5"), 4)
        XCTAssertTrue(harness.errors.joined().contains("Chưa hiệu chỉnh"))
        XCTAssertEqual(harness.run("api", "calibrationSave", Fixture.json(Fixture.evidence(64))), 0)
        XCTAssertEqual(harness.run("set", "--brightness", "5"), 64)
        XCTAssertEqual(keyboard.writes, [])

        XCTAssertEqual(harness.run("set", "--effect", "5", "--brightness", "1", "--speed", "2", "--color", "3"), 0)
        XCTAssertEqual(keyboard.config, Fixture.real([10: 5, 72: 1, 73: 0x23]).bytes)
        XCTAssertTrue(harness.text.contains("Độ sáng: 1, tốc độ: 2, màu: 3"))

        harness.output = []
        XCTAssertEqual(harness.run("backups"), 0)
        XCTAssertEqual(harness.output.count, 1)
        XCTAssertTrue(harness.text.contains("Trước khi chỉnh đèn"))
        let id = try XCTUnwrap(harness.output[0].components(separatedBy: " ").first)
        XCTAssertEqual(harness.run("restore", id), 0)
        XCTAssertEqual(keyboard.config, Fixture.real.bytes)
        XCTAssertEqual(harness.run("restore", "../x"), 4)
        XCTAssertEqual(keyboard.writes.count, 2)
    }

    func testAPI() throws {
        let harness = try harness()
        XCTAssertEqual(harness.run("api", "snapshot"), 0)
        XCTAssertEqual(harness.output, [#"{"rawHex":"\#(Hex.compact(Fixture.real.bytes))"}"#])
        XCTAssertEqual(harness.run("api", "setLighting", #"{"effectId":5}"#), 4)
        XCTAssertEqual(harness.errors.first, "code: not_calibrated")
        XCTAssertEqual(harness.run("api", "nope"), 64)
    }

    func testUsageErrorsNeverOpenTheDevice() throws {
        let harness = try harness()
        for arguments in [
            ["set"], ["set", "--effect"], ["set", "--effect", "x"], ["set", "--palette", "1"], ["set", "5"],
            ["set", "--speed", "1", "--speed", "2"], ["restore"], ["restore", "a", "b"], ["api"],
            ["calibrate-save", "--slot-base", "58", "--brightness-max", "4"], ["selftest-write", "x"], ["backups", "x"],
            ["write-identity"], ["keyboard", "x"], ["keyboard-set"], ["keyboard-set", "--sleep"], ["keyboard-set", "--sleep", "x"],
            ["keyboard-set", "--sleep", "2", "--knob", "1"], ["keyboard-set", "--debounce", "2"],
            ["palette", "x"], ["palette-set"], ["palette-set", "--effect", "1", "--slot", "0"],
            ["palette-set", "--effect", "1", "--slot", "0", "--rgb"], ["palette-set", "--effect", "1", "--rgb", "102030"],
            ["palette-set", "--effect", "1", "--slot", "0", "--rgb", "10203"], ["palette-set", "--effect", "1", "--slot", "0", "--rgb", "#10203"],
            ["palette-set", "--effect", "1", "--slot", "0", "--rgb", "10203040"],
            ["palette-set", "--effect", "1", "--slot", "0", "--rgb", "102030", "--rgb", "102030"],
            ["palette-restore"], ["palette-restore", "a", "b"],
        ] {
            XCTAssertEqual(harness.run(arguments), 64, "\(arguments)")
        }
        XCTAssertEqual(harness.opened, 0)
    }

    func testReadOnlyCommandsNeverWrite() throws {
        let keyboard = MockKeyboard()
        let harness = try harness(keyboard)
        harness.interruptAfterSleeps = 1
        harness.input = Array(repeating: "", count: 10)
        for command in ["status", "probe", "watch", "learn", "backups", "keyboard", "palette"] { XCTAssertEqual(harness.run(command), 0, command) }
        XCTAssertGreaterThan(keyboard.transferCount, 20)
        XCTAssertEqual(keyboard.writes, [])
        XCTAssertEqual(keyboard.paletteWrites, [])
    }
}
