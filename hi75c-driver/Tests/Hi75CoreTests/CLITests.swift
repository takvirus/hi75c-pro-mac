import CryptoKit
import XCTest

@testable import Hi75Core

final class CLITests: XCTestCase {
    // MARK: status, help, usage

    func testStatusNeverOpensTheDevice() throws {
        let harness = try Harness()
        XCTAssertEqual(harness.run("status"), 0)
        XCTAssertTrue(harness.text.contains("(258A:010C): không thấy"))
        XCTAssertTrue(harness.text.contains("(3554:FA09): không thấy"))
        XCTAssertTrue(harness.text.contains("Bluetooth"))
        XCTAssertTrue(harness.text.contains("Cắm dây USB-C và gạt công tắc sang chế độ dây"))

        harness.output = []
        harness.devices = [.wired, .dongle]
        XCTAssertEqual(harness.run("status"), 0)
        XCTAssertFalse(harness.text.contains("không thấy"))
        XCTAssertFalse(harness.text.contains("Cắm dây"))
        XCTAssertEqual(harness.opened, 0)
        XCTAssertEqual(harness.transport.commands, [])
    }

    func testHelpAndUsageNeverOpenTheDevice() throws {
        let harness = try Harness()
        XCTAssertEqual(harness.run(), 0)
        XCTAssertEqual(harness.run("--help"), 0)
        XCTAssertEqual(harness.run("probe", "--help"), 0)
        XCTAssertEqual(harness.run("write"), 64)
        XCTAssertEqual(harness.run("probe", "--backup-dir"), 64)
        XCTAssertEqual(harness.run("watch", "--interval-ms", "0"), 64)
        XCTAssertEqual(harness.run("watch", "--interval-ms", "nan"), 64)
        XCTAssertEqual(harness.opened, 0)
    }

    // MARK: probe

    func testProbeReadsEverythingAndBacksItUp() throws {
        let config = Fixture.config([27: 2, 66: 3, 67: 0x21, 72: 4, 73: 0x35])
        let harness = try Harness(MockTransport(configs: [config]))
        XCTAssertEqual(harness.run("probe"), 0)
        XCTAssertEqual(harness.transport.commands, [.model, .config, .palette])
        XCTAssertTrue(harness.text.contains("giả thuyết A (58): cfg[66] độ sáng 3; cfg[67] = 0x21 → tốc độ 2, màu 1"))
        XCTAssertTrue(harness.text.contains("giả thuyết B (64): cfg[72] độ sáng 4; cfg[73] = 0x35 → tốc độ 3, màu 5"))
        XCTAssertTrue(harness.text.contains("7: 12 13 14"))
        XCTAssertTrue(harness.output.contains("cfg[27] chế độ hệ điều hành: 2"))

        let files = try harness.files()
        XCTAssertEqual(files.map { ($0 as NSString).lastPathComponent }, ["config.bin", "meta.json", "palette.bin"])
        let folder = harness.directory.appendingPathComponent((try XCTUnwrap(files.first) as NSString).deletingLastPathComponent)
        XCTAssertNotNil(folder.path.range(of: #"/backups/\d{8}-\d{6}$"#, options: .regularExpression))
        XCTAssertTrue(harness.text.contains(folder.path))

        let meta = try JSONDecoder().decode(
            BackupMeta.self, from: Data(contentsOf: folder.appendingPathComponent("meta.json")))
        XCTAssertEqual(meta.modelID, "0xA3")
        for (name, bytes) in [("config.bin", config.bytes), ("palette.bin", Fixture.palette)] {
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(name)), Data(bytes))
            let digest = SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(meta.files[name], .init(bytes: bytes.count, sha256: digest))
        }
    }

    func testProbeBackupOptions() throws {
        let harness = try Harness()
        XCTAssertEqual(harness.run("probe", "--no-backup"), 0)
        XCTAssertEqual(try harness.files(), [])

        // Same second twice: the second backup must not overwrite the first.
        let root = harness.directory.appendingPathComponent("elsewhere").path
        XCTAssertEqual(harness.run("probe", "--backup-dir", root), 0)
        XCTAssertEqual(harness.run("probe", "--backup-dir", root), 0)
        let files = try harness.files()
        XCTAssertEqual(files.count, 6)
        XCTAssertTrue(files.allSatisfy { $0.hasPrefix("elsewhere/") })
    }

    func testProbeRefusesOddBackupFolders() throws {
        let outside = try TemporaryFolder()
        let harness = try Harness() // its own folder plays the part of the home folder
        let file = harness.directory.appendingPathComponent("file")
        try Data().write(to: file)
        try FileManager.default.createSymbolicLink(
            at: harness.directory.appendingPathComponent("link"), withDestinationURL: outside.url)
        let missing = outside.url.appendingPathComponent("a/b").path
        let sibling = harness.directory.path + "-2/x" // shares the home folder's prefix only as text
        for path in [missing, sibling, harness.directory.path + "/link/x", harness.directory.path + "/../x", file.path] {
            XCTAssertEqual(harness.run("probe", "--backup-dir", path), 64, path)
        }
        XCTAssertEqual(harness.opened, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.url.path), [])

        // Positive controls: an existing folder anywhere, a new one inside the home folder.
        XCTAssertEqual(harness.run("probe", "--backup-dir", outside.url.path), 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.url.path).count, 1)
        XCTAssertEqual(harness.run("probe", "--backup-dir", harness.directory.path + "/new/deep"), 0)
    }

    func testProbeDoesNotBackUpABlockWithABadTrailer() throws {
        let harness = try Harness(MockTransport(configs: [Fixture.config([127: 0])]))
        XCTAssertEqual(harness.run("probe"), 4)
        XCTAssertTrue(harness.text.contains("SAI (5A 00)"))
        XCTAssertEqual(try harness.files(), [])
    }

    // MARK: failures, for every command that opens the device

    func testFailuresMapToExitCodes() throws {
        for command in ["probe", "watch", "learn"] {
            let missing = try Harness()
            missing.openError = Hi75Error.deviceNotFound
            XCTAssertEqual(missing.run(command), 2)
            XCTAssertTrue(missing.errors[0].contains("Không tìm thấy bàn phím"))

            let denied = try Harness()
            denied.openError = Hi75Error.accessDenied
            XCTAssertEqual(denied.run(command), 4)
            XCTAssertFalse(denied.errors[0].contains("sudo"))

            let wrong = try Harness()
            wrong.transport.modelReply[13] = 0x01
            XCTAssertEqual(wrong.run(command), 3)
            XCTAssertEqual(wrong.transport.commands, [.model])

            let broken = try Harness()
            broken.transport.configReply = { _ in [UInt8](repeating: 0, count: 520) }
            XCTAssertEqual(broken.run(command), 4)
            // `learn` checks the model once more, before it asks for anything.
            XCTAssertEqual(broken.transport.commands, (command == "learn" ? [.model] : []) + [.model, .config])
            XCTAssertEqual(try broken.files(), [])
        }
    }

    // MARK: watch

    /// The lock is given back between reads, so each one connects and checks the model anew.
    private func repeated(_ commands: [ReadCommand], _ count: Int) -> [ReadCommand] {
        Array(repeating: commands, count: count).flatMap { $0 }
    }

    func testWatchPrintsEachChangeUntilInterrupted() throws {
        let harness = try Harness(MockTransport(configs: [
            Fixture.config(), Fixture.config([66: 0xBB]), Fixture.config([66: 0xBB]),
            Fixture.config(effect: 6, [66: 0xBB, 27: 2, 30: 1]),
        ]))
        harness.interruptAfterSleeps = 4
        XCTAssertEqual(harness.run("watch", "--interval-ms", "250"), 0)
        XCTAssertEqual(harness.sleeps, [0.25, 0.25, 0.25, 0.25])
        XCTAssertEqual(harness.transport.commands, repeated([.model, .config], 4))
        XCTAssertEqual(harness.output.filter { $0.hasPrefix("cfg[") }, [
            "cfg[66] 0x00 → 0xBB  ← giả thuyết A (58): độ sáng của hiệu ứng 5; giả thuyết B (64): độ sáng của hiệu ứng 2",
            "cfg[10] 0x05 → 0x06  ← số hiệu ứng",
            "cfg[27] 0x00 → 0x02  ← chế độ hệ điều hành",
            "cfg[30] 0x00 → 0x01",
        ])
    }

    /// `watch | head -1`: a closed pipe no longer kills the process, so it has to stop by itself.
    func testWatchStopsWhenNobodyReadsTheOutput() throws {
        struct ClosedPipe: Error {}
        let harness = try Harness()
        harness.interruptAfterSleeps = 50 // so that a failure does not hang
        harness.outputError = ClosedPipe()
        XCTAssertEqual(harness.run("watch"), 0)
        XCTAssertEqual(harness.sleeps, [])
    }

    func testWatchOnceAfterComparesOnce() throws {
        let harness = try Harness(MockTransport(configs: [Fixture.config(), Fixture.config([24: 1])]))
        XCTAssertEqual(harness.run("watch", "--once-after", "3"), 0)
        XCTAssertEqual(harness.sleeps, [3])
        XCTAssertEqual(harness.transport.commands, [.model, .config, .model, .config])
        XCTAssertEqual(harness.output, ["cfg[24] 0x00 → 0x01  ← có thể là hẹn giờ ngủ"])
    }

    // MARK: learn

    private func calibration(_ harness: Harness) throws -> CalibrationFile {
        let files = try harness.files()
        XCTAssertEqual(files.count, 1)
        let name = try XCTUnwrap(files.first)
        XCTAssertNotNil(name.range(of: #"^calibration-\d{8}-\d{6}\.json$"#, options: .regularExpression))
        return try JSONDecoder().decode(
            CalibrationFile.self, from: Data(contentsOf: harness.directory.appendingPathComponent(name)))
    }

    func testLearnRunsAllStepsInOrder() throws {
        let low = Fixture.config([66: 2, 67: 0x20])
        let bright = Fixture.config([66: 3, 67: 0x20])
        let fast = Fixture.config([66: 2, 67: 0x30])
        let harness = try Harness(MockTransport(configs: [low, bright, bright, low, low, fast, fast, low, low]))
        harness.input = Array(repeating: "", count: 9) + [" S "]
        XCTAssertEqual(harness.run("learn"), 0)
        // Two reads per step, one for the skipped last step.
        XCTAssertEqual(harness.transport.commands, [.model] + repeated([.model, .config], 19))
        XCTAssertTrue(harness.text.contains("[6/10] Bấm Fn + \\ một lần"))

        let file = try calibration(harness)
        XCTAssertEqual(file.steps.map(\.id), [
            "brightness-up", "brightness-down", "speed-up", "speed-down", "color-next",
            "effect-next", "effect-next-2", "knob-light", "os-win", "os-mac",
        ])
        XCTAssertTrue(file.completed)
        XCTAssertEqual(file.steps[0].diff, [ByteChange(offset: 66, before: 2, after: 3)])
        XCTAssertEqual(file.steps[0].beforeHex, Hex.string(low.bytes))
        XCTAssertEqual(file.steps[0].afterHex, Hex.string(bright.bytes))
        XCTAssertEqual(file.steps.map(\.skipped), Array(repeating: false, count: 9) + [true])
        XCTAssertNil(file.steps[9].afterHex)
        XCTAssertEqual(file.summary.verdict, .base58)
        for line in file.summary.lines { XCTAssertTrue(harness.output.contains("- " + line.vi)) }
    }

    func testLearnKeepsFinishedStepsWhenItStopsEarly() throws {
        let harness = try Harness()
        harness.input = ["", ""] // then the input closes
        XCTAssertEqual(harness.run("learn"), 4)
        let file = try calibration(harness)
        XCTAssertFalse(file.completed)
        XCTAssertEqual(file.steps.count, 2)
        XCTAssertEqual(file.summary.verdict, .noDiff)
    }

    /// The app does not see what the command line does over the cable while it is closed.
    func testACommandThatMayWriteTakesAwayWhatTheAppKnows() throws {
        let id = "20260101-000000"
        let writing = [
            ["selftest-write"], ["set", "--effect", "3"], ["keyboard-set", "--sleep", "1"], ["palette-set", "--effect", "1", "--slot", "0", "--rgb", "FF0000"],
            ["palette-restore", id], ["restore", id],
        ] + ["setLighting", "setSleepTimer", "setKnobMode", "setPaletteColour", "resetPaletteColour", "restorePalette", "restoreBackup"].map { ["api", $0, "{}"] }
        let reading = [["help"], ["status"], ["probe"], ["watch", "--once-after", "1"], ["keyboard"], ["palette"], ["backups"], ["learn"]]
            + ["status", "readState", "snapshot", "listBackups", "calibrationAnalyze", "calibrationSave", "backUpNow", "nonsense"].map { ["api", $0, "{}"] }
        for (commands, isGone) in [(writing, true), (reading, false)] {
            for arguments in commands {
                XCTAssertNoThrow(try Command.parse(arguments), "control: \(arguments)")
                let harness = try Harness()
                let file = harness.directory.appendingPathComponent("bluetooth-known.json")
                try Data("{}".utf8).write(to: file)
                harness.openError = Hi75Error.deviceNotFound
                _ = harness.run(arguments)
                XCTAssertEqual(!FileManager.default.fileExists(atPath: file.path), isGone, "\(arguments)")
            }
        }
        XCTAssertEqual(writing.count + reading.count, 6 + 8 + Controller.Method.allCases.count + 1, "every method, and one that is none")
    }
}
