import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// The native side of the setup guide: what is remembered of it, and who may change that. The guide
/// itself is on the page; its checks are in check.mjs.
final class SetupTests: XCTestCase {
    private var folder: TemporaryFolder!
    private var file: URL { folder.url.appendingPathComponent(PreferencesStore.fileName) }
    private var store: PreferencesStore { PreferencesStore(directory: folder.url) }

    override func setUpWithError() throws { folder = try TemporaryFolder() }

    /// As `AppDelegate` does at every launch.
    private func launch() -> SetupSetting { SetupSetting(store.load().setup ?? SetupProgress(), store: store) }

    private func address(_ setting: SetupSetting) -> String { AppOrigin.start(in: .en, setup: setting.current).query() ?? "" }

    private final class Box: @unchecked Sendable { var reply: BridgeService.Reply?; var count = 0 }

    private func send(
        _ method: String, _ params: [String: Any], to setting: SetupSetting, access: BridgeService.Access = .full, frame: Bool = true,
        reopened: Box = Box()
    ) -> String {
        let service = BridgeService(
            controller: Controller(
                openTransport: { XCTFail("not the keyboard's business"); throw Hi75Error.deviceNotFound },
                listDevices: { XCTFail("nor this"); return [] }, supportDirectory: folder.url),
            access: access, wireless: nil, language: LanguageSetting(.en, store: nil) { _ in }, setup: setting,
            openSettings: { XCTFail("nor the settings") }, reopen: { reopened.count += 1 })
        let box = Box()
        service.submit(["method": method, "params": params], from: BridgeSender(isMainFrame: frame, scheme: "hi75", host: "app", port: 0)) {
            box.reply = $0
        }
        switch box.reply {
        case .success(let json): return json
        case .failure(let failure): return failure.code
        case nil: return "no reply"
        }
    }

    /// The way from the page to the file and the next launch.
    func testStepAndCompletionSurviveARelaunch() throws {
        XCTAssertEqual(address(launch()), "lang=en&setup=welcome", "nothing is recorded")
        for step in SetupStep.allCases {
            XCTAssertEqual(send("saveSetup", ["step": step.rawValue, "isComplete": false], to: launch()), "{}")
            XCTAssertEqual(address(launch()), "lang=en&setup=\(step.rawValue)", "quit halfway or put off: the same step again")
            XCTAssertEqual(store.load().setup?.isComplete, false)
        }
        XCTAssertEqual(send("saveSetup", ["step": NSNull(), "isComplete": true], to: launch()), "{}")
        XCTAssertEqual(store.load().setup, SetupProgress(step: nil, isComplete: true))
        XCTAssertEqual(address(launch()), "lang=en")
        // Opened again from the menu and quit in the middle: back to that step, still complete.
        XCTAssertEqual(send("saveSetup", ["step": "bluetooth", "isComplete": true], to: launch()), "{}")
        XCTAssertEqual(address(launch()), "lang=en&setupAgain=bluetooth")
        // The page is loaded anew within one run as well, after WebKit's process has died.
        let setting = launch()
        _ = send("saveSetup", ["step": NSNull(), "isComplete": true], to: setting)
        XCTAssertEqual(address(setting), "lang=en")
    }

    func testADamagedFileShowsTheGuideAgainAndLosesNothingElse() throws {
        for (setup, expected) in [
            ("5", "setup=welcome"), ("null", "setup=welcome"), ("[]", "setup=welcome"), ("{}", "setup=welcome"), (#""done""#, "setup=welcome"),
            (#"{"isComplete":1}"#, "setup=welcome"), (#"{"isComplete":"yes","step":"backup"}"#, "setup=backup"),
            (#"{"isComplete":true,"step":"no such step"}"#, nil), (#"{"isComplete":true}"#, nil),
        ] as [(String, String?)] {
            try Data(#"{"language":"vi","later":[1],"setup":\#(setup)}"#.utf8).write(to: file)
            XCTAssertEqual(address(launch()), ["lang=en", expected].compactMap { $0 }.joined(separator: "&"), setup)
            XCTAssertEqual(store.load().language, .vi, setup)
            _ = send("saveSetup", ["step": "connect", "isComplete": false], to: launch())
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary)
            XCTAssertEqual(object, ["language": "vi", "later": [1], "setup": ["step": "connect", "isComplete": false]], setup)
        }
        try Data("{".utf8).write(to: file)
        XCTAssertEqual(address(launch()), "lang=en&setup=welcome")
        // The other way round: a damaged language does not bring the guide back.
        try Data(#"{"language":7,"setup":{"isComplete":true}}"#.utf8).write(to: file)
        XCTAssertEqual([store.load().language == nil, launch().current.isComplete], [true, true])
        try store.update { $0.language = .vi }
        XCTAssertTrue(launch().current.isComplete)
    }

    func testOnlyThePageItselfAndOnlyWholeReportsAreTaken() throws {
        let setting = launch()
        let good: [String: Any] = ["step": "connect", "isComplete": false]
        for bad in [[:], ["step": "connect"], ["isComplete": true], ["step": "x", "isComplete": true], ["step": 1, "isComplete": true],
            ["step": "connect", "isComplete": 1], ["step": "connect", "isComplete": NSNull()], good.merging(["more": 1]) { $1 }] as [[String: Any]] {
            XCTAssertEqual(send("saveSetup", bad, to: setting), "invalid_params", "\(bad)")
        }
        XCTAssertEqual(send("saveSetup", good, to: setting, frame: false), "untrusted_sender")
        XCTAssertEqual(send("saveSetup", good, to: setting, access: .readOnly), "read_only")
        XCTAssertEqual(setting.current, SetupProgress())
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(send("saveSetup", good, to: setting), "{}", "control")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        // A check keeps it to itself.
        let unsaved = SetupSetting(SetupProgress(step: .ready), store: nil)
        _ = send("saveSetup", good, to: unsaved)
        XCTAssertEqual(unsaved.current.step, .connect)
    }

    func testProgressThatCannotBeSavedIsReportedAndStillCounts() throws {
        let blocked = folder.url.appendingPathComponent("file")
        try Data().write(to: blocked)
        let setting = SetupSetting(SetupProgress(), store: PreferencesStore(directory: blocked))
        XCTAssertEqual(send("saveSetup", ["step": "backup", "isComplete": false], to: setting), "file_error")
        XCTAssertEqual(setting.current.step, .backup)
    }

    func testReopeningHappensOncePerRequestAndNeverInACheck() {
        let reopened = Box()
        let setting = SetupSetting(SetupProgress(), store: nil)
        XCTAssertEqual(send("reopenApp", ["x": 1], to: setting, reopened: reopened), "invalid_params")
        XCTAssertEqual(send("reopenApp", [:], to: setting, access: .readOnly, reopened: reopened), "read_only")
        XCTAssertEqual(send("reopenApp", [:], to: setting, frame: false, reopened: reopened), "untrusted_sender")
        XCTAssertEqual(reopened.count, 0)
        XCTAssertEqual(send("reopenApp", [:], to: setting, reopened: reopened), "{}")
        XCTAssertEqual(reopened.count, 1)
    }
}
