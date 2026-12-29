import Synchronization
import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// The app with an item in the menu bar: the two choices, what it means for the window, and what it costs.
final class MenuBarTests: XCTestCase {
    private var folder: TemporaryFolder!
    private var store: PreferencesStore { PreferencesStore(directory: folder.url) }
    private var file: URL { folder.url.appendingPathComponent("preferences.json") }

    override func setUpWithError() throws { folder = try TemporaryFolder() }
    override func tearDown() { Disk.observer = nil }

    /// macOS, as far as the login items go. Nothing in the tests asks the real one.
    private final class FakeLoginItem: LoginItem, @unchecked Sendable {
        var current = LoginItemStatus.off
        /// What registering makes of it, and the answers.
        var becomes = LoginItemStatus.on
        var registering: Error?
        var unregistering: Error?
        var calls: [String] = []
        func status() -> LoginItemStatus { calls.append("status"); return current }
        func register() throws {
            calls.append("register")
            if let registering { if becomes == .needsApproval { current = becomes }; throw registering }
            current = becomes
        }
        func unregister() throws {
            calls.append("unregister")
            if let unregistering { throw unregistering }
            current = .off
        }
        var changes: [String] { calls.filter { $0 != "status" } }
    }
    private struct Odd: Error {}

    private func code(_ work: () throws -> Void) -> String? {
        do { try work(); return nil } catch { return BridgeFailure(error).code }
    }

    // MARK: The two choices

    func testBothAreOffUnlessTheFileSaysAPlainTrue() throws {
        XCTAssertEqual([Preferences().keepInMenuBar, Preferences().openAtLogin], [false, false])
        for text in ["{}", "", "{", "[]", "null"] + ["1", "0", "\"true\"", "null", "[true]", "{}", "\"\""].map({ "{\"keepInMenuBar\":\($0),\"openAtLogin\":\($0)}" }) {
            try Data(text.utf8).write(to: file)
            XCTAssertEqual([store.load().keepInMenuBar, store.load().openAtLogin], [false, false], text)
        }
        try Data(#"{"keepInMenuBar":true,"openAtLogin":true,"language":"en"}"#.utf8).write(to: file)
        XCTAssertEqual([store.load().keepInMenuBar, store.load().openAtLogin, store.load().language == .en], [true, true, true], "control")
        // Off is not written, so the file of somebody who never uses them stays as it was.
        try store.update { ($0.keepInMenuBar, $0.openAtLogin) = (false, false) }
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary, ["language": "en"])
    }

    func testTheItemIsThereOnlyOnceTheChoiceIsSaved() throws {
        let heard = Mutex<[Bool]>([])
        let setting = MenuBarSetting(store: store, loginItem: FakeLoginItem()) { isOn in heard.withLock { $0.append(isOn) } }
        XCTAssertFalse(setting.keepsInMenuBar)
        try setting.setKeepInMenuBar(true)
        XCTAssertTrue(setting.keepsInMenuBar)
        XCTAssertTrue(MenuBarSetting(store: store, loginItem: nil).keepsInMenuBar, "remembered")
        try setting.setKeepInMenuBar(false)
        XCTAssertFalse(MenuBarSetting(store: store, loginItem: nil).keepsInMenuBar)
        XCTAssertEqual(heard.withLock { $0 }, [true, false])

        // It cannot be saved, and in a check there is nowhere to save it.
        let blocked = folder.url.appendingPathComponent("file")
        try Data().write(to: blocked)
        let failing = MenuBarSetting(store: PreferencesStore(directory: blocked), loginItem: nil) { _ in XCTFail("changed") }
        XCTAssertNotNil(code { try failing.setKeepInMenuBar(true) })
        let check = MenuBarSetting(store: nil, loginItem: nil) { _ in XCTFail("changed") }
        XCTAssertEqual([code { try check.setKeepInMenuBar(true) }, code { try check.setOpenAtLogin(true) }], ["read_only", "read_only"])
        XCTAssertEqual([failing.keepsInMenuBar, check.keepsInMenuBar], [false, false])
        XCTAssertEqual(check.state(), AppStateReply(keepInMenuBar: false, openAtLogin: .unavailable, isOpenAtLoginWanted: false))
    }

    func testOpeningAtLoginNeedsTheItemAndGoesWithIt() throws {
        let login = FakeLoginItem()
        let setting = MenuBarSetting(store: store, loginItem: login)
        XCTAssertEqual(code { try setting.setOpenAtLogin(true) }, "login_needs_menu_bar")
        XCTAssertEqual(login.calls, [])
        try setting.setKeepInMenuBar(true)
        XCTAssertEqual(login.changes, [], "that alone registers nothing")
        try setting.setOpenAtLogin(true)
        XCTAssertEqual(login.changes, ["register"])
        XCTAssertEqual(setting.state(), AppStateReply(keepInMenuBar: true, openAtLogin: .on, isOpenAtLoginWanted: true))
        XCTAssertTrue(store.load().openAtLogin)
        try setting.setOpenAtLogin(false)
        XCTAssertEqual(login.changes, ["register", "unregister"])
        try setting.setOpenAtLogin(true)
        try setting.setKeepInMenuBar(false)
        XCTAssertEqual(login.changes, ["register", "unregister", "register", "unregister"], "it goes with the item")
        XCTAssertEqual(setting.state(), AppStateReply(keepInMenuBar: false, openAtLogin: .off, isOpenAtLoginWanted: false))
        XCTAssertEqual(store.load(), Preferences())
    }

    /// Taken off the list in System Settings: the page says so, and nobody puts it back.
    func testMacOSHasTheLastWordAndIsNotCorrected() throws {
        let login = FakeLoginItem()
        let setting = MenuBarSetting(store: store, loginItem: login)
        try setting.setKeepInMenuBar(true)
        try setting.setOpenAtLogin(true)
        login.calls = []
        for status in [LoginItemStatus.off, .needsApproval, .on] {
            login.current = status
            for again in [setting, MenuBarSetting(store: store, loginItem: login)] {
                XCTAssertEqual(again.state(), AppStateReply(keepInMenuBar: true, openAtLogin: status, isOpenAtLoginWanted: true))
            }
        }
        XCTAssertEqual(login.changes, [])
    }

    func testEveryAnswerOfMacOSHasItsWords() throws {
        for (problem, becomes, words) in [
            (LoginItemProblem.alreadyRegistered, LoginItemStatus.off, AppStrings.loginAlreadyRegistered), (.deniedByUser, .off, AppStrings.loginDenied),
            (.invalidSignature, .off, AppStrings.loginSignature), (.notRegistered, .off, AppStrings.loginNotRegistered),
            (.deniedByUser, .needsApproval, nil), // on the list and switched off there: the page tells that from the state
        ] {
            let login = FakeLoginItem()
            (login.registering, login.becomes) = (problem, becomes)
            let setting = MenuBarSetting(store: store, loginItem: login)
            try setting.setKeepInMenuBar(true)
            do {
                try setting.setOpenAtLogin(true)
                XCTAssertNil(words, "\(problem)")
                XCTAssertEqual(setting.state().openAtLogin, .needsApproval)
            } catch let failure as BridgeFailure {
                XCTAssertEqual(failure.code, "login_refused")
                for language in Language.allCases { XCTAssertTrue(failure.message[language].hasSuffix(try XCTUnwrap(words)[language]), "\(problem)") }
                XCTAssertEqual([store.load().openAtLogin, setting.state().isOpenAtLoginWanted], [false, false])
            }
            try setting.setKeepInMenuBar(false)
        }
        // Leaving: not being there is as good, and any other answer is told, with the choice off all the same.
        for (error, expected) in [(LoginItemProblem.notRegistered as Error, nil), (Odd(), "login_not_left")] {
            let login = FakeLoginItem()
            let setting = MenuBarSetting(store: store, loginItem: login)
            try setting.setKeepInMenuBar(true)
            try setting.setOpenAtLogin(true)
            login.unregistering = error
            XCTAssertEqual(code { try setting.setKeepInMenuBar(false) }, expected)
            XCTAssertEqual([setting.keepsInMenuBar, store.load().keepInMenuBar, store.load().openAtLogin], [false, false, false])
        }
    }

    /// It said yes, and it is not there. That is told as what it is, and nothing is remembered as wanted.
    func testMacOSThatTakesItWithoutAWordAndDoesNot() throws {
        for status in [LoginItemStatus.off, .notFound] {
            let login = FakeLoginItem()
            login.becomes = status
            let setting = MenuBarSetting(store: store, loginItem: login)
            try setting.setKeepInMenuBar(true)
            XCTAssertThrowsError(try setting.setOpenAtLogin(true)) { error in
                let failure = BridgeFailure(error)
                XCTAssertEqual(failure.code, "login_refused")
                for language in Language.allCases { XCTAssertTrue(failure.message[language].contains(status.rawValue), failure.message[language]) }
            }
            XCTAssertEqual([setting.state().isOpenAtLoginWanted, store.load().openAtLogin, MenuBarSetting(store: store, loginItem: login).state().isOpenAtLoginWanted], [false, false, false])
            login.becomes = .on
            try setting.setOpenAtLogin(true)
            XCTAssertEqual([setting.state().isOpenAtLoginWanted, store.load().openAtLogin], [true, true], "control")
            // Refused later on: what is in memory follows the file.
            (login.current, login.registering) = (.off, Odd())
            XCTAssertThrowsError(try setting.setOpenAtLogin(true))
            XCTAssertEqual([setting.state().isOpenAtLoginWanted, store.load().openAtLogin], [false, false])
            try setting.setKeepInMenuBar(false)
        }
    }

    /// macOS opens the app although neither file nor switch says so. It is seen, and can be ended.
    func testAnItemThatWasLeftBehindCanBeTakenOff() throws {
        let login = FakeLoginItem()
        login.current = .on
        let setting = MenuBarSetting(store: store, loginItem: login)
        XCTAssertEqual(setting.state(), AppStateReply(keepInMenuBar: false, openAtLogin: .on, isOpenAtLoginWanted: false))
        try setting.setOpenAtLogin(false)
        XCTAssertEqual(login.changes, ["unregister"])
        XCTAssertEqual(setting.state().openAtLogin, .off)
        XCTAssertEqual([setting.keepsInMenuBar, store.load().keepInMenuBar], [false, false], "without the first switch")
    }

    private func service(_ setting: MenuBarSetting?, _ access: BridgeService.Access = .full, keyboard: MockKeyboard = MockKeyboard(), wireless: WirelessMonitor? = nil,
        support: URL? = nil, devices: @escaping @Sendable () -> [USBDeviceID] = { [.wired] }) -> BridgeService {
        let controller = Controller(
            openTransport: { keyboard }, listDevices: devices, supportDirectory: support ?? folder.url, now: { Fixture.date }, sleep: { _ in })
        let language = LanguageSetting(.vi, store: nil) { _ in }, setup = SetupSetting(SetupProgress(isComplete: true), store: nil)
        guard let setting else {
            return BridgeService(controller: controller, access: access, wireless: wireless, language: language, setup: setup, openSettings: {}, reopen: {})
        }
        return BridgeService(controller: controller, access: access, wireless: wireless, language: language, setup: setup, menuBar: setting, openSettings: {}, reopen: {})
    }

    private final class Box: @unchecked Sendable { var reply: BridgeService.Reply? }
    @discardableResult
    private func ask(_ service: BridgeService, _ method: String, _ params: [String: Any] = [:], from caller: WriteNews.Caller = .page) -> BridgeService.Reply? {
        let box = Box(), done = expectation(description: method)
        service.accept(["method": method, "params": params], from: caller) { box.reply = $0; done.fulfill() }
        wait(for: [done], timeout: 10)
        return box.reply
    }

    /// The population: how often macOS is asked, by what happens. Only the page's section and the switches do.
    func testMacOSIsAskedOnlyForTheSectionAndTheSwitches() throws {
        let login = FakeLoginItem()
        func calls(_ work: () throws -> Void) rethrows -> Int { let before = login.calls.count; try work(); return login.calls.count - before }
        try store.update { ($0.keepInMenuBar, $0.openAtLogin) = (true, true) }
        XCTAssertEqual(calls { XCTAssertTrue(MenuBarSetting(store: store, loginItem: login).keepsInMenuBar) }, 0, "the start of the app")
        let setting = MenuBarSetting(store: store, loginItem: login), service = service(setting)
        let own: Set = [AppMethod.appState, .appSetMenuBar, .appSetOpenAtLogin]
        for method in AppMethod.allCases where !own.contains(method) { XCTAssertEqual(calls { ask(service, method.rawValue) }, 0, method.rawValue) }
        for method in Controller.Method.allCases { XCTAssertEqual(calls { ask(service, method.rawValue) }, 0, method.rawValue) }
        XCTAssertEqual(calls { ask(service, "appState") }, 1, "control: the section")
        XCTAssertGreaterThan(calls { ask(service, "appSetOpenAtLogin", ["isOn": true]) }, 0, "control: the switch")
        // Also when the file says that it was never switched on: macOS may know better.
        let never = MenuBarSetting(store: PreferencesStore(directory: folder.url.appendingPathComponent("friend")), loginItem: login)
        XCTAssertEqual(calls { XCTAssertEqual(never.state(), AppStateReply(keepInMenuBar: false, openAtLogin: .on, isOpenAtLoginWanted: false)) }, 1)
        // A check has none; see `testMacOSIsAskedAboutTheLoginInOnePlace` for the line that says so.
        let check = self.service(nil, .readOnly)
        XCTAssertEqual(calls { for method in own { ask(check, method.rawValue, method == .appState ? [:] : ["isOn": true]) } }, 0)
        guard case .success(let json) = ask(check, "appState") else { return XCTFail("no answer") }
        XCTAssertEqual(json, #"{"isOpenAtLoginWanted":false,"keepInMenuBar":false,"openAtLogin":"unavailable"}"#)
        guard case .failure(let refusal) = ask(check, "appSetMenuBar", ["isOn": true]) else { return XCTFail("a check changed it") }
        XCTAssertEqual(refusal.code, "read_only")
    }

    // MARK: With a window and without

    func testWhereTheAppIsAndWhatClosingMeans() {
        typealias Facts = [Bool]
        let table: [(keeps: Bool, hasWindow: Bool, item: Bool, dock: Bool, quits: Bool)] = [
            (false, false, false, true, true), (false, true, false, true, true), // as ever
            (true, true, true, true, false), (true, false, true, false, false),
        ]
        for row in table {
            let presence = AppPresence(keepsInMenuBar: row.keeps, hasWindow: row.hasWindow)
            XCTAssertEqual([presence.hasItem, presence.isInDock, presence.quitsWithLastWindow], [row.item, row.dock, row.quits] as Facts, "\(row)")
            XCTAssertTrue(presence.hasItem || presence.isInDock, "the app is to be seen somewhere")
            XCTAssertTrue(presence.opensWindowAtStart(isLoginStart: false), "somebody opened it")
            XCTAssertEqual(presence.opensWindowAtStart(isLoginStart: true), !row.keeps)
        }
    }

    /// The delegate asks the table above and decides nothing of it for itself.
    func testTheDelegateGoesByTheTable() throws {
        let source = try app("AppDelegate.swift")
        for line in [
            "func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { presence.quitsWithLastWindow }",
            "guard !presence.quitsWithLastWindow else { return }",
            "if !presence.isInDock { NSApp.setActivationPolicy(.accessory) }",
            "if presence.opensWindowAtStart(isLoginStart: Self.isLoginStart) { showWindow() } else { NSApp.setActivationPolicy(.accessory) }",
            "guard let keyboard, presence.hasItem != (item != nil) else { return }",
        ] { XCTAssertEqual(source.components(separatedBy: line).count, 2, line) }
        XCTAssertEqual(source.components(separatedBy: "MenuBarItem(").count, 2, "made in one place")
    }

    private func app(_ file: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hi75App/" + file), encoding: .utf8)
    }

    /// Whoever still holds the web view keeps its process alive. The app itself cannot be run here, so
    /// this holds on to the lines that let go; what WebKit does then is in `testAWebViewThatIsLetGoIsGone`.
    func testAClosedWindowIsLetGo() throws {
        XCTAssertTrue(try app("AppDelegate.swift").contains("window?.letGo { [weak self] hasLostAChoice in\n            self?.window = nil\n"))
        let window = try app("WebWindow.swift")
        for line in [
            "await window.hi75Settled()", "activityMonitor?.stop()", "activityMonitor = nil", "webView.navigationDelegate = nil", "webView.uiDelegate = nil",
            "content.removeAllScriptMessageHandlers()", "content.removeAllUserScripts()", "window.contentView = nil",
        ] { XCTAssertTrue(window.contains(line), line) }
    }

    func testTheSecondStartLearnsWhoTheFirstOneIs() throws {
        try Data("999999999999 and more".utf8).write(to: folder.url.appendingPathComponent("app.lock"))
        func acquire(_ build: String = "", isApp: @escaping (Int32) -> Bool = { $0 == getpid() }) -> InstanceLock.Outcome { InstanceLock.acquire(in: folder.url, build: build, isApp: isApp) }
        var first: InstanceLock.Outcome? = acquire("0.16.0 12 34")
        guard case .acquired = first else { return XCTFail("not acquired") }
        guard case .heldByAnother(let id, let build) = acquire() else { return XCTFail("second got in") }
        XCTAssertEqual(id, getpid(), "and nothing of what was there")
        XCTAssertEqual(build, "0.16.0 12 34")
        // Held by a version that writes nothing: what an earlier 0.16 has left is still there, whole. Its
        // process is gone, or the number is that of something else by now.
        guard case .heldByAnother(let gone, let old) = acquire(isApp: { _ in false }) else { return XCTFail("second got in") }
        XCTAssertNil(gone)
        XCTAssertNil(old)
        XCTAssertEqual(SecondStart.decide(own: BuildIdentity(text: "0.16.1 56 78"), running: old), .handOver, "at once, as before 0.16")
        XCTAssertTrue(try app("AppDelegate.swift").contains("{ id in\n            Self.others.contains { $0.processIdentifier == id }"), "who counts in the app")
        // And a file without a number in it.
        for text in ["", "            ", "x", "-5", "0"] {
            let handle = try FileHandle(forWritingTo: folder.url.appendingPathComponent("app.lock"))
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
            guard case .heldByAnother(let id, let build) = acquire() else { return XCTFail("second got in") }
            XCTAssertNil(id, text)
            XCTAssertNil(build, text)
        }
        first = nil
        guard case .acquired = acquire() else { return XCTFail("not released") }
    }

    // MARK: Writes

    /// Every method there is, and whether it counts as a write: the ones that change the mock do, and
    /// both sides hear of the beginning and of the end, once each and in this order.
    func testEveryWriteIsAnnouncedAndNothingElse() throws {
        try CalibrationStore(url: folder.url.appendingPathComponent("calibration.json")).save(Fixture.calibration())
        let backup = try ReceiverBench.addBackup(in: folder.url)
        let knob = MockKeyboard().config[26]
        // Such that each has something to change; `ready` brings the mock there first.
        let params: [String: [String: Any]] = [
            "setLighting": ["effectId": 7], "setSleepTimer": ["value": 4], "setKnobMode": ["value": knob == 1 ? 0 : 1],
            "setPaletteColour": ["effectId": 5, "slot": 0, "rgb": "010203"], "resetPaletteColour": ["effectId": 5, "slot": 0], "restoreBackup": ["id": backup],
        ]
        func ready(_ method: String, _ keyboard: MockKeyboard) {
            if ["resetPaletteColour", "restorePalette"].contains(method) { ask(service(nil, keyboard: keyboard), "setPaletteColour", params["setPaletteColour"]!) }
            if method == "restoreBackup" { keyboard.config[10] = 3 }
        }
        var changed: Set<String> = []
        var announced: Set<String> = [], methods = 0
        for method in Controller.Method.allCases.map(\.rawValue) + AppMethod.allCases.map(\.rawValue) {
            for caller in [WriteNews.Caller.page, .menu] {
                let keyboard = MockKeyboard()
                ready(method, keyboard)
                let service = service(nil, keyboard: keyboard), before = [keyboard.config, keyboard.palette], written = keyboard.writes.count + keyboard.paletteWrites.count
                let heard = Mutex<[(WriteNews.Caller, Bool, Int, Bool)]>([])
                service.observeWrites { [unowned service] news in heard.withLock { $0.append((news.caller, news.isOver, news.underWay, service.isWriting)) } }
                ask(service, method, params[method] ?? [:], from: caller)
                service.accept(["method": "status"], from: .page) { _ in } // lets the news of the end arrive
                let done = expectation(description: "closed")
                service.close { done.fulfill() }
                wait(for: [done], timeout: 10)
                let news = heard.withLock { $0 }
                XCTAssertFalse(service.isWriting, method)
                if news.isEmpty { XCTAssertEqual(keyboard.writes.count + keyboard.paletteWrites.count, written, "\(method) wrote and was not announced"); continue }
                if before != [keyboard.config, keyboard.palette] { changed.insert(method) }
                announced.insert(method)
                XCTAssertEqual(news.map(\.1), [false, true], method)
                XCTAssertEqual(news.map(\.2), [1, 0], method)
                XCTAssertEqual(news.map(\.3), [true, false], method)
                XCTAssertTrue(news.allSatisfy { $0.0 == caller }, method)
            }
            methods += 1
        }
        print("writes announced: \(announced.count) of \(methods) methods: \(announced.sorted())")
        XCTAssertEqual(announced, [
            "setLighting", "setSleepTimer", "setKnobMode", "setPaletteColour", "resetPaletteColour", "restorePalette", "restoreBackup",
            "labRun", "receiverLighting", "labBluetoothRun", "bluetoothLighting",
        ])
        // The control: each of them did change the keyboard it was given. Three of the four without the
        // cable need another one. Round 2 of the lab is closed in the app; what it would do is opened here.
        for (method, change) in try wirelessWriters() { XCTAssertTrue(change, method); changed.insert(method) }
        XCTAssertEqual(changed, announced, "a writer that changed nothing here proves nothing")
    }

    /// The four without the cable, each through the service, and whether the keyboard has other settings then.
    private func wirelessWriters() throws -> [String: Bool] {
        var found: [String: Bool] = [:]
        func run(_ method: String, _ params: [String: Any], _ wireless: WirelessMonitor, _ url: URL, _ writes: () -> Int) {
            let service = service(nil, wireless: wireless, support: url, devices: { [] }), over = Mutex(0), before = writes()
            service.observeWrites { news in if news.isOver, news.method == method { over.withLock { $0 += 1 } } }
            if case .failure(let failure) = ask(service, method, params) { XCTFail("\(method): \(failure.code)") }
            for _ in 0..<200 where over.withLock({ $0 }) == 0 { usleep(5000) }
            XCTAssertEqual(over.withLock { $0 }, 1, method)
            found[method] = writes() > before
        }
        for method in ["receiverLighting", "labRun"] {
            let bench = try ReceiverBench(isRound2Open: true)
            bench.pass(8)
            run(method, method == "labRun" ? ["experiment": "Y1"] : ["effectId": 7], bench.monitor, bench.folder.url) { bench.world.writes.count }
        }
        let air = try BluetoothBench(isLightingOn: true)
        try air.gather()
        air.pass(20)
        run("bluetoothLighting", ["effectId": 7], air.monitor, air.folder.url) { air.world.writes.count }
        XCTAssertEqual(air.world.block[10], 7)
        let lab = try BluetoothBench()
        try lab.gather()
        run("labBluetoothRun", ["experiment": "B1", "block": try XCTUnwrap(lab.state.steps[0].block)], lab.monitor, lab.folder.url) { lab.world.writes.count }
        return found
    }

    // MARK: The page and the menu, one at a time

    /// Both ways, and by the service, whatever either of them shows. `changes` counts what the keyboard took.
    func testThePageAndTheMenuKeepOutOfEachOthersWay() throws {
        try CalibrationStore(url: folder.url.appendingPathComponent("calibration.json")).save(Fixture.calibration())
        func code(_ reply: BridgeService.Reply?) -> String? { if case .failure(let failure) = reply { failure.code } else { nil } }
        for (first, second, refusal) in [(WriteNews.Caller.menu, WriteNews.Caller.page, "menu_writing"), (.page, .menu, "not_now"), (.menu, .menu, "not_now")] {
            let keyboard = MockKeyboard(), service = service(nil, keyboard: keyboard)
            keyboard.transferDuration = 0.02
            let over = expectation(description: "the first")
            service.accept(["method": "setLighting", "params": ["effectId": 7]], from: first) { _ in over.fulfill() }
            for method in ["setLighting", "setSleepTimer", "restorePalette", "receiverLighting", "bluetoothLighting"] {
                XCTAssertEqual(code(ask(service, method, ["effectId": 5], from: second)), refusal, "\(first), then \(second): \(method)")
            }
            wait(for: [over], timeout: 10)
            for _ in 0..<200 where service.isWriting { usleep(5000) }
            XCTAssertEqual([keyboard.writes.count, Int(keyboard.config[10])], [1, 7])
            XCTAssertNil(code(ask(service, "setLighting", ["effectId": 5], from: second)), "control: afterwards it may")
        }
        // The page's own next one is let in while its last is under way, as ever.
        let keyboard = MockKeyboard(), service = service(nil, keyboard: keyboard)
        keyboard.transferDuration = 0.02
        service.accept(["method": "setLighting", "params": ["effectId": 7]], from: .page) { _ in }
        XCTAssertNil(code(ask(service, "setSleepTimer", ["value": 4])))
        // The page is busy, without a write: the menu waits, the page does not, and it ends with the page.
        for _ in 0..<200 where service.isWriting { usleep(5000) }
        func menu(_ effect: Int) -> String? { code(ask(service, "setLighting", ["effectId": effect], from: .menu)) }
        ask(service, "pageBusy", ["isOn": true, "hasChoices": false])
        XCTAssertEqual(service.menuObstacle(), .pageBusy)
        XCTAssertEqual([service.isBusy, service.isWriting], [true, false], "the app does not start anew meanwhile")
        XCTAssertEqual(menu(5), "not_now")
        XCTAssertNil(code(ask(service, "setSleepTimer", ["value": 10])))
        ask(service, "pageBusy", ["isOn": false, "hasChoices": false])
        XCTAssertNil(service.menuObstacle())
        XCTAssertFalse(service.isBusy)
        XCTAssertEqual(code(ask(service, "pageBusy", ["isOn": true])), "invalid_params", "it has to say which")
        XCTAssertNil(menu(5))
        // What is lost with the page is what was chosen, and no open dialog. Who waits for it hears of each change, once.
        let heard = Mutex(0)
        service.observePage { heard.withLock { $0 += 1 } }
        for hasChoices in [true, false] {
            for _ in 1...2 { ask(service, "pageBusy", ["isOn": true, "hasChoices": hasChoices]) }
            XCTAssertEqual([service.pageIsGone(), service.pageIsGone()], [hasChoices, false])
        }
        XCTAssertEqual(heard.withLock { $0 }, 4)
        XCTAssertFalse(service.isBusy)
        for _ in 0..<200 where service.isWriting { usleep(5000) }
        XCTAssertNil(menu(7))
        // The guide.
        for progress in [SetupProgress(), SetupProgress(step: .connect, isComplete: true)] {
            let guided = BridgeService(
                controller: Controller(openTransport: { keyboard }, listDevices: { [.wired] }, supportDirectory: folder.url, now: { Fixture.date }, sleep: { _ in }),
                access: .full, wireless: nil, language: LanguageSetting(.vi, store: nil) { _ in }, setup: SetupSetting(progress, store: nil), openSettings: {}, reopen: {})
            XCTAssertEqual(guided.menuObstacle(), .setup)
            XCTAssertEqual(code(ask(guided, "setLighting", ["effectId": 8], from: .menu)), "not_now")
            XCTAssertNil(code(ask(guided, "status", from: .menu)), "it can look")
        }
    }

    func testTheItemStaysWhileSomethingIsWritten() throws {
        try CalibrationStore(url: folder.url.appendingPathComponent("calibration.json")).save(Fixture.calibration())
        let keyboard = MockKeyboard(), setting = MenuBarSetting(store: store, loginItem: FakeLoginItem()), service = service(setting, keyboard: keyboard)
        try setting.setKeepInMenuBar(true)
        keyboard.transferDuration = 0.03
        service.accept(["method": "setLighting", "params": ["effectId": 7]], from: .page) { _ in }
        guard case .failure(let refusal) = ask(service, "appSetMenuBar", ["isOn": false]) else { return XCTFail("taken away") }
        XCTAssertEqual(refusal.code, "write_under_way")
        XCTAssertTrue(setting.keepsInMenuBar)
        for _ in 0..<500 where service.isWriting { usleep(5000) }
        guard case .success = ask(service, "appSetMenuBar", ["isOn": false]) else { return XCTFail("control") }
        XCTAssertFalse(setting.keepsInMenuBar)
        // While it goes nothing begins in its menu any more. Asked at the moment of the switch itself.
        let said = Mutex<[MenuObstacle?]>([]), box = Mutex<BridgeService?>(nil)
        let slow = MenuBarSetting(store: store, loginItem: FakeLoginItem()) { isOn in if !isOn { said.withLock { $0.append(box.withLock { $0 }?.menuObstacle()) } } }
        let other = self.service(slow, keyboard: keyboard)
        box.withLock { $0 = other }
        try slow.setKeepInMenuBar(true)
        ask(other, "appSetMenuBar", ["isOn": false])
        XCTAssertEqual(said.withLock { $0 }, [.writing])
        XCTAssertNil(other.menuObstacle(), "and that ends with it")
        box.withLock { $0 = nil }
        // An open menu ends with its item, for the reader as well.
        let item = try app("MenuBarItem.swift")
        XCTAssertTrue(item.contains("func takeAway() {\n        isOpen = false\n        desk.menuClosed()\n        NSStatusBar.system.removeStatusItem(item)"))
    }

    // MARK: Another build in the place of this one

    func testWhatHappensWhenTheAppWasReplaced() throws {
        let one = BuildIdentity(text: "1"), two = BuildIdentity(text: "2")
        let table: [(BuildIdentity?, BuildIdentity?, Bool, WindowRequest)] = [
            (one, one, false, .show), (one, one, true, .show), (one, two, false, .startAnew), (one, two, true, .startAnewLater),
            // While it is copied, moved away, or was never readable.
            (one, nil, false, .show), (one, nil, true, .show), (nil, two, false, .show), (nil, nil, true, .show), (nil, two, true, .show), (nil, nil, false, .show),
        ]
        for (started, onDisk, isWriting, expected) in table { XCTAssertEqual(WindowRequest.decide(started: started, onDisk: onDisk, isBusy: isWriting), expected) }
        XCTAssertEqual(Set(table.map(\.3)), Set(WindowRequest.allCases))
        for (own, running, expected) in [(one, "1", .handOver), (one, "2", .takeOver), (one, nil, .handOver), (nil, "1", .handOver), (nil, nil, .handOver)] as [(BuildIdentity?, String?, SecondStart)] {
            XCTAssertEqual(SecondStart.decide(own: own, running: running), expected)
        }

        // What tells two builds apart, on a disk.
        let app = folder.url.appendingPathComponent("X.app"), contents = app.appendingPathComponent("Contents")
        let binary = contents.appendingPathComponent("MacOS/X"), info = contents.appendingPathComponent("Info.plist")
        func plist(_ version: String) throws { try (["CFBundleShortVersionString": version, "CFBundleExecutable": "X"] as NSDictionary).write(to: info) }
        func date(_ seconds: TimeInterval) throws { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: binary.path) }
        XCTAssertNil(BuildIdentity(bundle: app))
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try plist("0.16.0")
        XCTAssertNil(BuildIdentity(bundle: app), "half of it")
        try Data(count: 10).write(to: binary)
        try date(1000)
        let first = try XCTUnwrap(BuildIdentity(bundle: app))
        XCTAssertEqual(BuildIdentity(bundle: app), first, "the same as long as nobody touches it")
        let copy = folder.url.appendingPathComponent("Y.app")
        try FileManager.default.copyItem(at: app, to: copy)
        XCTAssertEqual(BuildIdentity(bundle: copy), first, "a copy is the same build")
        try plist("0.16.1")
        XCTAssertNotEqual(BuildIdentity(bundle: app), first, "the version")
        try plist("0.16.0")
        XCTAssertEqual(BuildIdentity(bundle: app), first, "control")
        try date(2000)
        XCTAssertNotEqual(BuildIdentity(bundle: app), first, "another build of the same version")
        try Data(count: 11).write(to: binary)
        try date(1000)
        XCTAssertNotEqual(BuildIdentity(bundle: app), first, "the size")
        XCTAssertLessThan(first.text.utf8.count, 80, "it fits into the lock file")
    }

    /// Everybody who opens a window on request asks first, and nobody ends the process with a request unsent.
    func testTheDelegateLooksAtTheBundleFirst() throws {
        let source = try app("AppDelegate.swift")
        func body(_ start: String) throws -> String { try XCTUnwrap(source.components(separatedBy: start).dropFirst().first?.components(separatedBy: "\n    }").first, start) }
        XCTAssertTrue(try body("private func openWindow() {").contains("WindowRequest.decide(started: build, onDisk: BuildIdentity(bundle: Bundle.main.bundleURL), isBusy: keyboard.service.isBusy)"))
        XCTAssertTrue(source.contains("{ [weak self] in self?.openWindow() }\n            item.hasWindow"), "the item")
        XCTAssertTrue(source.contains("@objc private func wasOpenedAgain() { openWindow() }"), "a second start")
        XCTAssertTrue(try body("func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {").contains("openWindow()"))
        // Without looking: the start, a new switch, the menu of the app that has the window, a page that has to be finished first, and a restart that failed.
        XCTAssertEqual(source.components(separatedBy: "showWindow()").count - 1, 7)
        XCTAssertEqual(source.components(separatedBy: "exit(0)").count - 1, 1)
        XCTAssertTrue(source.contains("DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }"))
        XCTAssertTrue(try body("private func startAnew() {").contains("isNewStartDue = keyboard?.service.isBusy == true\n        if !isNewStartDue { reopen() }"))
        XCTAssertEqual(source.components(separatedBy: " reopen()").count - 1, 2, "its declaration, and the one that knows that nobody is busy")
        for (start, line) in [
            ("private func pageHasChanged() {", "if isNewStartDue { startAnew() }"), ("private func hasHeard(_ news: WriteNews) {", "if isNewStartDue { startAnew() }"),
            // Closed first, and only then is there another one; and nothing else lets go of the lock.
            ("private func reopen() {", "keyboard.close { [self] in startAnother() }"), ("private func startAnother() {", "instanceLock = nil"),
            ("@objc private func wasReplaced(_ notification: Notification) {", "guard isMeant else { return }\n        NSApp.terminate(nil)"),
            ("@objc private func wasReplaced(_ notification: Notification) {", "onDisk: BuildIdentity(bundle: Bundle.main.bundleURL), hasOther: !Self.others.isEmpty)"),
        ] { XCTAssertTrue(try body(start).contains(line), "\(start) \(line)") }
        XCTAssertEqual(source.components(separatedBy: "startAnother()").count - 1, 2)
        XCTAssertEqual(source.components(separatedBy: "openApplication(").count - 1, 1)
    }

    func testWhoMayAskTheAppToEnd() {
        let one = BuildIdentity(text: "1"), two = BuildIdentity(text: "2")
        for (asking, started, onDisk, hasOther, expected) in [
            ("2", one, one, true, true), ("2", one, two, false, true), ("2", nil, nil, true, true),
            ("2", one, one, false, false), ("2", one, nil, false, false), // anybody can send it
            ("1", one, two, true, false), (nil, one, two, true, false), // the same build hands over, and nobody asks for nothing
        ] as [(String?, BuildIdentity?, BuildIdentity?, Bool, Bool)] {
            XCTAssertEqual(EndRequest.isMeant(asking: asking, started: started, onDisk: onDisk, hasOther: hasOther), expected, "\(asking ?? "nil") \(hasOther)")
        }
    }

    /// Nobody watches when nobody can see the item.
    func testWhenTheItemIsSeen() {
        for hasItem in [false, true] { for asleep in [false, true] { for away in [false, true] {
            var activity = ItemActivity()
            (activity.hasItem, activity.areScreensAsleep, activity.isSessionAway) = (hasItem, asleep, away)
            XCTAssertEqual(activity.isSeen, hasItem && !asleep && !away)
        } } }
        XCTAssertEqual(Mirror(reflecting: ItemActivity()).children.count, 3, "a new reason has to be in the table")
        let source = try? app("AppDelegate.swift")
        for line in ["itemActivity.areScreensAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0", "NSWorkspace.sessionDidResignActiveNotification", "NSWorkspace.sessionDidBecomeActiveNotification"] {
            XCTAssertEqual(source?.contains(line), true, line)
        }
    }

    /// The window is not the write's: whoever asked for it may be gone, and it is made once and to the end.
    func testAWriteOutlivesTheOneWhoAskedForIt() throws {
        try CalibrationStore(url: folder.url.appendingPathComponent("calibration.json")).save(Fixture.calibration())
        let keyboard = MockKeyboard(), service = service(nil, keyboard: keyboard)
        keyboard.transferDuration = 0.02
        final class Window: @unchecked Sendable { var answers = 0 }
        var window: Window? = Window()
        weak let gone = window
        let over = expectation(description: "over")
        service.observeWrites { if $0.isOver { over.fulfill() } }
        service.accept(["method": "setLighting", "params": ["effectId": 7]], from: .page) { [weak window] _ in window?.answers += 1 }
        window = nil
        XCTAssertNil(gone)
        XCTAssertTrue(service.isWriting, "control: it is under way")
        wait(for: [over], timeout: 10)
        XCTAssertEqual(keyboard.writes.count, 1)
        XCTAssertEqual(keyboard.config[10], 7)
        XCTAssertFalse(service.isWriting)
    }

    // MARK: What it costs without a window

    @MainActor
    func testAnIdleMinuteWithOnlyTheItem() async throws {
        let bench = try BluetoothBench(isLightingOn: true)
        try bench.gather()
        bench.pass(20)
        let world = bench.world, looks = LookCounter(world)
        let monitor = WirelessMonitor(
            link: looks, desk: bench.desk, keys: world, log: { _, _ in }, hasTimer: false, uptime: { world.time },
            date: { Date(timeIntervalSince1970: world.time) })
        let status = Mutex(0)
        let service = service(nil, wireless: monitor, support: bench.folder.url, devices: { status.withLock { $0 += 1 }; return [] })
        let desk = MenuDesk(service: service, later: { _, _ in }) {}
        func minute(_ seconds: TimeInterval = 60) -> (presence: Int, status: Int, sent: Int, files: Int, looks: Int) {
            let files = Mutex(0), all = Mutex(0), path = bench.folder.url.path
            Disk.observer = { look, url in
                guard url.path.hasPrefix(path) else { return }
                all.withLock { $0 += 1 }
                if look != .stamp { files.withLock { $0 += 1 } }
            }
            defer { Disk.observer = nil }
            let before = (looks.presenceChecks, status.withLock { $0 }, looks.opened)
            let end = world.time + seconds
            while world.time < end, let interval = monitor.queue.sync(execute: { monitor.pace.interval }) {
                let start = world.time
                monitor.queue.sync { monitor.tick() }
                _ = desk.look // what is drawn when something has changed
                world.time = max(world.time, start + (monitor.queue.sync { monitor.pace.interval } ?? 0))
                _ = interval
            }
            world.time = max(world.time, end)
            return (looks.presenceChecks - before.0, status.withLock { $0 } - before.1, looks.opened - before.2, files.withLock { $0 }, all.withLock { $0 })
        }

        XCTAssertEqual(minute().presence, 0, "nobody watches")
        monitor.setHasItem(true)
        monitor.queue.sync {}
        let first = minute(), idle = minute()
        print("only the item, first minute: \(first)")
        print("only the item, an idle minute: \(idle)")
        XCTAssertLessThanOrEqual(first.sent, 1, "the battery at most; here it was read a moment ago")
        XCTAssertLessThanOrEqual(idle.presence, 6)
        XCTAssertGreaterThan(idle.presence, 0, "control: it does look")
        XCTAssertEqual([idle.status, idle.sent, idle.files], [0, 0, 0])
        // The keyboard sleeps and wakes six times in the minute, and somebody types all the time but for a breath.
        var paces: Set<String> = []
        func restless(isTyping: Bool) -> (presence: Int, status: Int, sent: Int, files: Int) {
            let start = world.time, before = (looks.presenceChecks, status.withLock { $0 }, looks.opened), files = Mutex(0), path = bench.folder.url.path
            Disk.observer = { look, url in if url.path.hasPrefix(path), look != .stamp { files.withLock { $0 += 1 } } }
            defer { Disk.observer = nil }
            var next = start
            while world.time < start + 60 {
                world.place = Int((world.time - start) / 5) % 2 == 0 ? .absent : .bluetooth
                if isTyping { world.lastKeyAt = world.time }
                if world.time >= next {
                    monitor.queue.sync { monitor.tick() }
                    _ = desk.look
                    let pace = monitor.queue.sync { monitor.pace }
                    paces.insert("\(pace)")
                    next = world.time + (pace.interval ?? 0)
                }
                world.time += 0.5
            }
            return (looks.presenceChecks - before.0, status.withLock { $0 } - before.1, looks.opened - before.2, files.withLock { $0 })
        }
        for isTyping in [true, false] {
            let woken = restless(isTyping: isTyping)
            print("only the item, a minute with six sleeps and wakes, \(isTyping ? "typing" : "keys at rest"): \(woken)")
            XCTAssertLessThanOrEqual(woken.presence, 7)
            XCTAssertEqual([woken.status, woken.sent, woken.files], [0, 0, 0])
        }
        XCTAssertEqual(paces, ["item"], "never closer")
        world.place = .bluetooth
        // Typing brings no read either: a read by the item's own clock would show here.
        world.lastKeyAt = world.time
        XCTAssertEqual(minute(300).sent, 0)

        // Controls: the same counters, with the menu opening, and with a window.
        let before = status.withLock { $0 }, counted = Mutex(0)
        Disk.observer = { look, _ in if look != .stamp { counted.withLock { $0 += 1 } } }
        desk.menuOpened()
        try await settle(desk)
        Disk.observer = nil
        XCTAssertGreaterThan(counted.withLock { $0 }, 0, "the counter of the disk does count")
        print("only the item, the menu opens: files \(counted.withLock { $0 })")
        XCTAssertEqual(status.withLock { $0 } - before, 1, "asked when the menu opens")
        monitor.setVisible(true)
        monitor.queue.sync {}
        XCTAssertEqual(minute().presence, 30, "with a window")
        monitor.setVisible(false)
        monitor.setHasItem(false)
        monitor.queue.sync {}
        XCTAssertEqual(minute().presence, 0, "the displays sleep")
    }

    @MainActor
    private func settle(_ desk: MenuDesk) async throws {
        for _ in 0..<500 where desk.isAsking { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(desk.isAsking)
    }

    /// The item looks every 10 s, which is a longer gap than `BluetoothDesk` trusts. That is for the
    /// experiments; a change of the lighting stands on what is on the disk, and is still possible.
    func testTheItemDoesNotLockTheLighting() throws {
        let bench = try BluetoothBench(isLightingOn: true)
        try bench.gather()
        bench.pass(20)
        XCTAssertEqual(bench.lighting.state, .ready, "control")
        bench.monitor.setVisible(false)
        bench.monitor.setHasItem(true)
        for _ in 0..<30 {
            bench.monitor.queue.sync { bench.monitor.tick() }
            bench.world.time += WirelessMonitor.Pace.item.interval! + WirelessMonitor.Pace.item.leeway
        }
        XCTAssertGreaterThan(WirelessMonitor.Pace.item.interval!, BluetoothDesk.longestGap, "control: it is longer")
        XCTAssertEqual(bench.lighting.state, .ready)
        XCTAssertNil(bench.light(.init(effectId: 7)))
        XCTAssertEqual(bench.lighting.last?.outcome.isDone, true)
    }

    /// Counts what is asked of macOS and how often the keyboard is opened, which every report needs.
    private final class LookCounter: WirelessLink, @unchecked Sendable {
        let inner: FakeBluetooth
        var presenceChecks = 0
        var opened = 0
        init(_ inner: FakeBluetooth) { self.inner = inner }
        func presence() -> WirelessPresence { presenceChecks += 1; return inner.presence() }
        func access() -> WirelessAccess { inner.access() }
        func requestAccess() -> Bool { false }
        func withChannel<T>(_ body: (WirelessChannel) -> T) -> Result<T, WirelessOpenFailure> { opened += 1; return inner.withChannel(body) }
        func withReceiver<T>(_ body: (ReceiverChannel) -> T) -> Result<T, WirelessOpenFailure> { opened += 1; return inner.withReceiver(body) }
        func withBluetoothWriter<T>(_ body: (BluetoothWriteChannel) -> T) -> Result<T, WirelessOpenFailure> { opened += 1; return inner.withBluetoothWriter(body) }
    }

    /// The item alone on a `FakeBluetooth`, with everything that is said and asked kept.
    private func itemAlone(_ place: WirelessPresence = .bluetooth) -> (world: FakeBluetooth, looks: LookCounter, monitor: WirelessMonitor, log: LogBox) {
        let world = FakeBluetooth(), looks = LookCounter(world), log = LogBox()
        let monitor = WirelessMonitor(
            link: looks, desk: nil, keys: world, log: { entry, _ in log.lines.withLock { $0.append(entry) } }, hasTimer: false, uptime: { world.time },
            date: { Date(timeIntervalSince1970: world.time) })
        world.place = place
        monitor.setHasItem(true)
        return (world, looks, monitor, log)
    }
    private final class LogBox: Sendable { let lines = Mutex<[WirelessLogEntry]>([]) }

    /// Ticks when the timer would, and says which paces there were.
    private func pass(_ seconds: TimeInterval, _ world: FakeBluetooth, _ monitor: WirelessMonitor, each: (TimeInterval) -> Void = { _ in }) -> Set<String> {
        let start = world.time
        var next = start, paces: Set<String> = []
        while world.time < start + seconds {
            each(world.time - start)
            if world.time >= next {
                monitor.queue.sync { monitor.tick() }
                let pace = monitor.queue.sync { monitor.pace }
                paces.insert("\(pace)")
                next = world.time + (pace.interval ?? 0)
            }
            world.time += 0.5
        }
        return paces
    }

    /// An hour in which the keyboard sleeps and wakes ten times and is typed on in between, with nobody looking.
    func testAnHourWithOnlyTheItemIsQuiet() throws {
        for hasWindow in [false, true] {
            let (world, _, monitor, log) = itemAlone()
            monitor.setVisible(hasWindow)
            monitor.queue.sync {}
            log.lines.withLock { $0 = [] } // the start of the app
            let paces = pass(3600, world, monitor) { at in
                let part = at.truncatingRemainder(dividingBy: 360)
                world.place = part < 60 ? .absent : .bluetooth
                if part >= 60, part < 200 { world.lastKeyAt = world.time }
            }
            let lines = log.lines.withLock { $0.filter { $0 != .access(.granted) } }, reads = world.requests.map(\.read)
            print("an hour with \(hasWindow ? "a window" : "only the item"): \(lines.count) lines, battery \(reads.count { $0 == .battery }), settings \(reads.count { $0 == .config })")
            if hasWindow {
                XCTAssertGreaterThan(lines.count, 40, "control")
                XCTAssertGreaterThan(reads.count { $0 == .config }, 5, "control")
                XCTAssertTrue(paces.contains("fast"), "control")
                continue
            }
            XCTAssertEqual(lines, [], "it would list when the user sat down, all day")
            XCTAssertLessThanOrEqual(log.lines.withLock { $0.count }, 1, "that there is the permission is said once")
            XCTAssertEqual(reads.count { $0 == .config }, 0, "the settings wait for the menu")
            XCTAssertEqual(reads.count { $0 == .battery }, 2, "once in half an hour")
            XCTAssertEqual(paces, ["item"])
            XCTAssertNotNil(monitor.snapshot().battery, "shown on, although the keyboard went away meanwhile")
        }
    }

    /// The receiver is always there: the battery is read once, and what is beside the item goes after an hour,
    /// by the clock on the wall. Told when it goes, as nothing else happens then.
    func testAnOldBatteryIsNotBesideTheItem() throws {
        let (world, looks, monitor, _) = itemAlone(.receiver)
        world.percent = 18
        let told = Mutex(0), now = Mutex(world.time)
        monitor.observe { told.withLock { $0 += 1 } }
        func text() -> String { ItemLook(monitor.snapshot(), hasFailed: false, now: Date(timeIntervalSince1970: now.withLock { $0 })).text }
        func pass(_ seconds: TimeInterval) { _ = self.pass(seconds, world, monitor); now.withLock { $0 = world.time } }
        pass(30)
        XCTAssertEqual([text(), "\(looks.opened)"], ["18%", "1"])
        pass(3300)
        XCTAssertEqual(text(), "18%")
        let before = told.withLock { $0 }
        pass(400)
        XCTAssertEqual(text(), "")
        XCTAssertEqual(told.withLock { $0 }, before + 1)
        pass(7200)
        XCTAssertEqual([text(), "\(looks.opened)"], ["", "1"], "and nothing is read because time passes")
        XCTAssertEqual(monitor.snapshot().battery?.percent, 18, "the menu still says it")
        open(monitor)
        now.withLock { $0 = world.time }
        XCTAssertEqual(text(), "18%", "read for the menu")
    }

    /// It is asked once in half an hour, whether it answers or not, and whether it can be opened or not.
    func testAKeyboardThatDoesNotAnswerIsNotAskedAtEveryWake() throws {
        for (name, change) in [("silent", { $0.isSilent = true }), ("cannot be opened", { $0.openFailure = .refused(5) })] as [(String, (FakeBluetooth) -> Void)] {
            let (world, looks, monitor, _) = itemAlone()
            change(world)
            _ = pass(1700, world, monitor) { at in world.place = at.truncatingRemainder(dividingBy: 120) < 20 ? .absent : .bluetooth }
            XCTAssertEqual(looks.opened, 1, name)
            _ = pass(300, world, monitor) { at in world.place = at.truncatingRemainder(dividingBy: 120) < 20 ? .absent : .bluetooth }
            XCTAssertEqual(looks.opened, 2, "\(name): control, half an hour later")
        }
    }

    /// Ten minutes with the menu open: what was read for the opening, and once more after a write.
    func testAnOpenMenuReadsNothingBecauseTimePasses() throws {
        for link in [WirelessPresence.bluetooth, .receiver] {
            let (world, looks, monitor, log) = itemAlone(link)
            _ = pass(20, world, monitor)
            open(monitor)
            let opened = looks.opened, lines = log.lines.withLock { $0.count }
            XCTAssertEqual(opened, 2, "\(link)")
            let paces = pass(600, world, monitor) { at in if at.truncatingRemainder(dividingBy: 60) < 20 { world.lastKeyAt = world.time } }
            XCTAssertEqual([looks.opened, log.lines.withLock { $0.count }], [opened, lines], "\(link)")
            XCTAssertEqual(paces, ["item"])
            XCTAssertGreaterThan(try XCTUnwrap(monitor.menuSnapshot().age), 599, "and the menu knows how old it is")
            world.time += 5
            open(monitor, isAgain: true)
            XCTAssertEqual(looks.opened, opened + 1, "after a write")
            XCTAssertLessThan(try XCTUnwrap(monitor.menuSnapshot().age), 1)
            // Nor does the log list when the keyboard goes to sleep under a menu that was left open.
            let after = log.lines.withLock { $0.count }
            world.place = .absent
            _ = pass(60, world, monitor)
            XCTAssertEqual(log.lines.withLock { $0.count }, after)
        }
    }

    /// What goes wrong is written also when nobody looks.
    func testAFailureIsWrittenWithOnlyTheItem() {
        let (world, _, monitor, log) = itemAlone()
        world.openFailure = .refused(5)
        _ = pass(60, world, monitor)
        XCTAssertEqual(log.lines.withLock { $0.count { $0 == .notOpened(.refused(5)) } }, 1)
        world.openFailure = nil
        world.permission = .denied
        world.place = .absent
        _ = pass(20, world, monitor)
        world.place = .bluetooth
        _ = pass(60, world, monitor)
        XCTAssertEqual(log.lines.withLock { $0.last }, .access(.denied))
    }

    private func open(_ monitor: WirelessMonitor, isAgain: Bool = false) {
        let done = expectation(description: "over")
        monitor.menuOpened(isAgain: isAgain) { done.fulfill() }
        wait(for: [done], timeout: 10)
    }

    /// The settings are fresh only when they were read for this opening, or a moment before it.
    func testTheMenuGoesByWhatWasReadForIt() throws {
        let (world, looks, monitor, _) = itemAlone()
        _ = pass(20, world, monitor)
        XCTAssertEqual(world.requests.map(\.read), [.battery])
        XCTAssertFalse((monitor.menuSnapshot().age != nil))
        open(monitor)
        XCTAssertEqual(world.requests.map(\.read), [.battery, .battery, .config])
        XCTAssertTrue((monitor.menuSnapshot().age != nil))
        monitor.menuClosed()
        // Twice in a row, and later.
        world.time += 4 // in seconds and not by the constant: five are allowed
        open(monitor)
        XCTAssertEqual([looks.opened, (monitor.menuSnapshot().age != nil) ? 1 : 0], [2, 1])
        monitor.menuClosed()
        world.time += 2
        world.isKeyHeld = true
        open(monitor)
        XCTAssertEqual([looks.opened, (monitor.menuSnapshot().age != nil) ? 1 : 0], [2, 0], "older than that: not by what is known")
        XCTAssertTrue(monitor.menuSnapshot().state.isReading, "it waits for the keys, and says that it is coming")
        XCTAssertEqual(monitor.queue.sync { monitor.pace }, .fast, "somebody waits")
        world.isKeyHeld = false
        _ = pass(3, world, monitor)
        XCTAssertEqual([looks.opened, (monitor.menuSnapshot().age != nil) ? 1 : 0], [3, 1])
        // A key since: what it changed on the keyboard is not known.
        monitor.menuClosed()
        world.lastKeyAt = world.time
        world.time += 2
        open(monitor)
        XCTAssertEqual(looks.opened, 4)
        // After a write, and when it is open for long, nothing earlier counts.
        world.time += 3
        open(monitor, isAgain: true)
        XCTAssertEqual([looks.opened, (monitor.menuSnapshot().age != nil) ? 1 : 0], [5, 1])
        // Closed before the keys were at rest: nothing is read for it any more.
        monitor.menuClosed()
        world.time += 60
        world.isKeyHeld = true
        open(monitor)
        monitor.menuClosed()
        world.isKeyHeld = false
        XCTAssertEqual(pass(60, world, monitor).subtracting(["item"]), [])
        XCTAssertEqual(looks.opened, 5)
        XCTAssertFalse(monitor.menuSnapshot().state.isReading)
        // With no key used at all in between: five seconds, and no more, are a moment.
        do {
            let (world, looks, monitor, _) = itemAlone()
            _ = pass(20, world, monitor) // the battery, once
            for (seconds, reads) in [(30.0, 2), (4, 2), (6, 3), (59, 4)] {
                world.time += seconds
                open(monitor)
                XCTAssertEqual([looks.opened, (monitor.menuSnapshot().age != nil) ? 1 : 0], [reads, 1], "\(seconds) s later")
                monitor.menuClosed()
            }
        }
        // A keyboard that does not answer is asked once, and what was known does not become fresh.
        world.isSilent = true
        open(monitor)
        XCTAssertEqual([looks.opened, (monitor.menuSnapshot().age != nil) ? 1 : 0, monitor.menuSnapshot().state.isReading ? 1 : 0], [6, 0, 0])
        _ = pass(20, world, monitor)
        XCTAssertEqual(looks.opened, 6)
        for (name, change) in [
            ("no permission", { world, _ in world.permission = .denied }), ("nothing there", { world, _ in world.place = .absent }),
            ("on the cable", { world, _ in world.place = .wired }), ("closing", { _, monitor in monitor.stop() }),
        ] as [(String, (FakeBluetooth, WirelessMonitor) -> Void)] {
            let (world, looks, monitor, _) = itemAlone()
            change(world, monitor)
            world.time += 100
            open(monitor)
            XCTAssertEqual(looks.opened, 0, name)
            XCTAssertFalse(monitor.menuSnapshot().state.isReading, name)
        }
    }

    /// Who draws the item is told when something it shows has changed, and only then.
    func testNewsOnlyWhenThereAreSome() throws {
        let world = FakeBluetooth()
        world.place = .bluetooth
        let monitor = WirelessMonitor(link: world, desk: nil, keys: world, log: { _, _ in }, hasTimer: false, uptime: { world.time }, date: { Date(timeIntervalSince1970: world.time) })
        let told = Mutex(0)
        monitor.setHasItem(true)
        monitor.observe { told.withLock { $0 += 1 } }
        func looks(_ count: Int) -> Int {
            let before = told.withLock { $0 }
            for _ in 0..<count { monitor.queue.sync { monitor.tick() }; world.time += 10 }
            return told.withLock { $0 } - before
        }
        XCTAssertGreaterThan(looks(3), 0, "the first read")
        XCTAssertEqual(looks(30), 0, "nothing new")
        world.place = .absent
        XCTAssertEqual(looks(3), 1, "gone")
        monitor.observe(nil)
        world.place = .bluetooth
        XCTAssertEqual(looks(3), 0, "nobody to tell")
    }
}
