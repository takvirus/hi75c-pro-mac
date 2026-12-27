import XCTest

@testable import Hi75Core

final class DeviceLockTests: XCTestCase {
    private var folder: TemporaryFolder!
    private var url: URL { folder.url.appendingPathComponent("deep/device.lock") }

    override func setUpWithError() throws { folder = try TemporaryFolder() }

    private func assertBusy(_ work: @autoclosure () throws -> Void, line: UInt = #line) {
        XCTAssertThrowsError(try work(), line: line) { XCTAssertEqual($0 as? Hi75Error, .busy, line: line) }
    }

    /// Holds the lock file the way another process would: through its own open file.
    private final class Outsider {
        private let descriptor: Int32

        init?(_ url: URL) {
            descriptor = open(url.path, O_RDWR | O_CREAT, 0o600)
            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
                close(descriptor)
                return nil
            }
        }

        deinit { close(descriptor) }
    }

    func testThreadsAndInstancesExcludeEachOther() throws {
        let holder = DeviceLock(url: url)
        let (held, release) = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
        let done = expectation(description: "holder is done")
        nonisolated(unsafe) let lock = holder
        Thread.detachNewThread {
            try? lock.exclusively {
                held.signal()
                release.wait()
            }
            done.fulfill()
        }
        held.wait()
        assertBusy(try DeviceLock(url: url, timeout: 0.1).exclusively { XCTFail("ran while the lock was held") })
        release.signal()
        wait(for: [done], timeout: 5)
        XCTAssertEqual(try DeviceLock(url: url, timeout: 0.1).exclusively { 7 }, 7)
    }

    func testWaitsForTheHolderToFinish() throws {
        let holder = DeviceLock(url: url)
        let held = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let lock = holder
        nonisolated(unsafe) var isFinished = false
        Thread.detachNewThread {
            try? lock.exclusively {
                held.signal()
                Thread.sleep(forTimeInterval: 0.2)
                isFinished = true
            }
        }
        held.wait()
        XCTAssertTrue(try DeviceLock(url: url).exclusively { isFinished })
    }

    /// The in-process lock plays no part here, so this is what a second process would see.
    func testOtherProcessesAreExcludedBothWays() throws {
        let lock = DeviceLock(url: url, timeout: 0.1)
        try lock.exclusively { XCTAssertNil(Outsider(url), "the file is locked while work runs") }

        var outsider = Outsider(url)
        XCTAssertNotNil(outsider)
        assertBusy(try lock.exclusively { XCTFail("ran while another process held the file") })
        outsider = nil
        XCTAssertNoThrow(try lock.exclusively {})
    }

    func testReleasedAfterAnErrorAndNotReentrant() throws {
        let lock = DeviceLock(url: url, timeout: 0.1)
        XCTAssertThrowsError(try lock.exclusively { throw Hi75Error.deviceNotFound })
        try lock.exclusively { assertBusy(try lock.exclusively {}) }
        XCTAssertNoThrow(try lock.exclusively {})
    }

    func testUnusableLockFileFailsClosed() throws {
        try Data().write(to: folder.url.appendingPathComponent("deep")) // a file where the folder should be
        XCTAssertThrowsError(try DeviceLock(url: url).exclusively { XCTFail("ran without a lock") }) {
            XCTAssertEqual(($0 as? Hi75Error)?.code, "file_error")
        }
    }

    // MARK: Everything that touches the keyboard

    /// Every CLI command, also for `BackupKeeperTests`. The switch makes a new one fail to compile until it is added here.
    static func arguments(_ command: Command) -> [String] {
        switch command {
        case .help: return ["--help"]
        case .status: return ["status"]
        case .probe: return ["probe"]
        case .watch: return ["watch"]
        case .learn: return ["learn"]
        case .selfTestWrite: return ["selftest-write"]
        case .set: return ["set", "--effect", "5"]
        case .keyboard: return ["keyboard"]
        case .keyboardSet(.sleep): return ["keyboard-set", "--sleep", "4"]
        case .keyboardSet(.knob): return ["keyboard-set", "--knob", "1"]
        case .palette: return ["palette"]
        case .paletteSet: return ["palette-set", "--effect", "1", "--slot", "0", "--rgb", "102030"]
        case .paletteRestore: return ["palette-restore", "saved"]
        case .backups: return ["backups"]
        case .restore: return ["restore", "saved"]
        case .api(let method, _): return ["api", method, parameters(Controller.Method(rawValue: method)!)]
        }
    }

    static var everyCommand: [Command] {
        [
            .help, .status, .probe(backup: true, backupRoot: nil), .watch(interval: 1, onceAfter: nil), .learn,
            .selfTestWrite, .set(effect: 5, brightness: nil, speed: nil, color: nil), .backups, .restore(id: "saved"),
            .keyboard, .keyboardSet(.sleep(4)), .keyboardSet(.knob(1)),
            .palette, .paletteSet(effect: 1, slot: 0, rgb: []), .paletteRestore(id: "saved"),
        ] + Controller.Method.allCases.map { .api(method: $0.rawValue, json: "") }
    }

    static func parameters(_ method: Controller.Method) -> String {
        switch method {
        case .status, .readState, .snapshot, .listBackups, .backUpNow, .restorePalette: return "{}"
        case .calibrationAnalyze:
            return #"{"before":"\#(Fixture.hex())","after":"\#(Fixture.hex([72: 1]))","kind":"brightness"}"#
        case .calibrationSave: return Fixture.json(Fixture.evidence())
        case .setLighting: return #"{"effectId":6}"#
        case .setSleepTimer: return #"{"value":4}"#
        case .setKnobMode: return #"{"value":1}"#
        case .setPaletteColour: return #"{"effectId":5,"slot":3,"rgb":"00ff80"}"#
        case .resetPaletteColour: return #"{"effectId":5,"slot":3}"#
        case .restoreBackup: return #"{"id":"saved"}"#
        }
    }

    static func preparedHarness() throws -> (Harness, MockKeyboard) {
        let keyboard = MockKeyboard()
        let harness = try Harness()
        harness.keyboard = keyboard
        harness.devices = [.wired]
        harness.interruptAfterSleeps = 2
        harness.input = Array(repeating: "", count: 10)
        XCTAssertEqual(harness.run("api", "calibrationSave", Fixture.json(Fixture.evidence())), 0)
        let backups = harness.directory.appendingPathComponent("backups")
        let made = try Backup.write(
            modelID: 0xA3, config: Fixture.real([10: 2]).block, palette: Fixture.realPalette([21: 1]), label: BackupLabel(reason: .manual), root: backups, date: Fixture.date)
        try FileManager.default.moveItem(at: made, to: backups.appendingPathComponent("saved"))
        try OriginalPalette.keep(Fixture.validatedPalette(), in: harness.directory)
        return (harness, keyboard)
    }

    func testEveryTransferOfEveryCommandHappensUnderTheLock() throws {
        let offline: Set = ["--help", "status"] // these two never talk to the keyboard
        for command in Self.everyCommand {
            let arguments = Self.arguments(command)
            let (harness, keyboard) = try Self.preparedHarness()
            let before = keyboard.transferCount
            XCTAssertNotNil(Outsider(harness.lockFile), "control: the file is free between commands")
            keyboard.onTransfer = { XCTAssertNil(Outsider(harness.lockFile), "\(arguments) works without the lock") }
            // Waiting for the user, or for the next poll, must leave the keyboard to others.
            if case .selfTestWrite = command {} else if ["watch", "learn"].contains(arguments[0]) {
                harness.onSleep = { XCTAssertNotNil(Outsider(harness.lockFile), "\(arguments) sleeps with the lock") }
            }
            XCTAssertEqual(harness.run(arguments), 0, "\(arguments) \(harness.errors)")
            if !offline.contains(arguments[0]) {
                XCTAssertGreaterThan(keyboard.transferCount, before, "\(arguments)")
            }
        }
    }

    func testEveryCommandReportsBusyWithoutATransfer() throws {
        for command in Self.everyCommand {
            let arguments = Self.arguments(command)
            if ["--help", "status"].contains(arguments[0]) { continue }
            let (harness, keyboard) = try Self.preparedHarness()
            harness.lockTimeout = 0.05
            let before = keyboard.transferCount
            let outsider = Outsider(harness.lockFile)
            XCTAssertEqual(harness.run(arguments), 4, "\(arguments)")
            XCTAssertTrue(harness.errors.contains { $0.contains("đang dùng bàn phím") }, "\(arguments)")
            XCTAssertEqual(keyboard.transferCount, before, "\(arguments)")
            withExtendedLifetime(outsider) {}
        }
        XCTAssertEqual(Hi75Error.busy.code, "busy")
    }
}
