import AppKit
import Hi75AppSupport
import Hi75Core
import Hi75USB
import WebKit

/// `--smoke`: opens the real window on the real bridge, looks at the page, writes a report and a
/// picture, and exits. The bridge is read-only here (`BridgeService.Access.readOnly`), so
/// nothing on this path can change the keyboard, whatever the page does.
@MainActor
final class SmokeRunner: NSObject {
    private static let handlerName = "hi75smoke"
    private static let firstRoundLimit: TimeInterval = 10
    /// How long the page gets to ask for `readState` itself once it knows the status.
    private static let ownReadLimit: TimeInterval = 2.5
    private static let totalLimit: TimeInterval = 90

    private let options: LaunchOptions.Smoke
    private let language: LanguageSetting
    private let setup: SetupSetting
    private var keyboard: KeyboardSide!
    private var page: WebWindow!
    private var report: [String: Any] = [:]
    private var problems: [String] = []
    private var scriptErrors: [[String: Any]] = []
    private var loadResult: Result<Void, Error>?
    private var firstReplies: [String: BridgeService.Reply] = [:]
    private var callCounts: [String: Int] = [:]
    private var refusals: [String: Int] = [:]
    private var isFinished = false

    init(options: LaunchOptions.Smoke, language: LanguageSetting, setup: SetupSetting) {
        self.options = options
        self.language = language
        self.setup = setup
    }

    func start() {
        keyboard = .check(language: language, setup: setup)
        page = WebWindow(keyboard: keyboard, language: language, setup: setup, smoke: (Self.errorHook, self, Self.handlerName))
        if options.isSmall { page.window.setContentSize(WebWindow.smallestSize) }
        page.onLoad = { [weak self] error in
            guard let self, loadResult == nil else { return }
            loadResult = error.map { .failure($0) } ?? .success(())
        }
        page.bridge.onReply = { [weak self] method, reply in
            guard let self else { return }
            if case .failure(let failure) = reply { refusals["\(method): \(failure.code)", default: 0] += 1 }
            callCounts[method, default: 0] += 1
            if firstReplies[method] == nil { firstReplies[method] = reply }
        }
        page.window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.totalLimit) { [self] in
            problems.append("timed out after \(Int(Self.totalLimit)) s")
            finish()
        }
        Task {
            await run()
            finish()
        }
    }

    private func run() async {
        guard await wait(Self.firstRoundLimit, until: { self.loadResult != nil }) else {
            return problems.append("the page did not load")
        }
        if case .failure(let error) = loadResult { return problems.append("the page did not load: \(error)") }
        if !(await wait(Self.firstRoundLimit, until: { self.firstReplies["status"] != nil })) {
            problems.append("the page never asked for the status")
        }
        // The Lab tab is not shown in a check, and is opened all the same.
        if let tab = options.tab { await evaluate("document.getElementById('tab-\(tab == .backups ? "keyboard" : tab.rawValue)').click()") }
        if options.tab == .backups { await evaluate("document.getElementById('backups-toggle').click()") }

        // The page does not ask for the state while the wizard or the shortcuts are on screen.
        // Then the check asks, through the page's own bridge.
        var askedBy = "page"
        if !(await wait(Self.ownReadLimit, until: { self.firstReplies["readState"] != nil })) {
            askedBy = "check"
            await evaluate("await HI75Bridge.call('readState').catch(() => null)")
            _ = await wait(Self.firstRoundLimit, until: { self.firstReplies["readState"] != nil })
        }
        report["status"] = describe(firstReplies["status"])
        report["readState"] = describe(firstReplies["readState"])
        report["readStateAskedBy"] = askedBy

        report["isWirelessReaderConstructed"] = keyboard.wireless != nil

        await waitForTab()
        await collectFacts()
        await takeSnapshot("snapshot.png")
        await switchLanguage()
        await openSetupFromTheMenu()
        if options.measuresVisibility { await measureVisibility() }
    }

    private func waitForTab() async {
        let isReady: String
        switch options.tab {
        case nil where options.setupStep != nil:
            // The status and the number of backups come one after the other, and change the picture.
            isReady = "return Boolean(document.querySelector('#setup:not([hidden])[data-state]:not([data-state=looking]) h2'));"
        case .shortcuts:
            isReady = """
                const frame = document.getElementById('shortcuts-frame');
                return Boolean(frame && frame.contentDocument.readyState === 'complete' && frame.contentDocument.querySelector('#board *'));
                """
        case .keyboard:
            isReady = "return Boolean(document.querySelector('#panel-keyboard h2'));"
        case .backups:
            isReady = "return Boolean(document.querySelector('#backup-list li, #backup-error:not([hidden])'));"
        case .lab:
            isReady = "return Boolean(document.querySelector('#panel-lab h2'));"
        case nil:
            isReady = "return Boolean(document.querySelector('#panel-light h2'));"
        }
        let deadline = Date(timeIntervalSinceNow: 5)
        var hasSettled = false
        while !hasSettled, Date() < deadline {
            hasSettled = await evaluate(isReady) as? Bool == true
            if !hasSettled { await pause(0.1) }
        }
        if !hasSettled, options.setupStep != nil { problems.append("the setup guide is still looking after 5 seconds") }
        await pause(0.7) // transitions
    }

    /// The refusals at the end are live checks: whether they work depends on WebKit.
    private func collectFacts() async {
        let facts = await evaluate("""
            const text = (el) => (el ? el.innerText.trim() : null);
            const shown = (selector) => [...document.querySelectorAll(selector)].filter((el) => el.checkVisibility());
            const frame = document.getElementById('shortcuts-frame');
            const refusal = async (handlers) => {
              try { await handlers.hi75.postMessage({ method: 'status', params: {} }); return 'ACCEPTED'; }
              catch (error) { return HI75Refusal(error); }
            };
            const HI75Refusal = (error) => { try { return JSON.parse(error.message).code; } catch { return String(error); } };
            // Names the rule that stopped the request, so that no other failure looks like the CSP.
            const cspAnswer = new Promise((resolve) => {
              document.addEventListener('securitypolicyviolation', (e) => resolve(`refused by ${e.effectiveDirective}`), { once: true });
              fetch('style.css').then(() => resolve('ACCEPTED'), () => setTimeout(() => resolve('failed for another reason'), 500));
            });
            return JSON.stringify({
              bridgeMode: window.HI75Bridge.mock === null ? 'native' : 'mock',
              isMockStripVisible: shown('#mock-bar, #mock-badge').length > 0,
              heading: text(document.querySelector('h1')),
              connectionBadge: text(document.getElementById('connection')),
              selectedTab: text(document.querySelector('[role=tab][aria-selected=true]')),
              panelHeadings: shown('.panel h2, .panel h3').map(text),
              visibleErrors: shown('.error').map(text),
              setup: shown('#setup').length > 0 && {
                title: text(document.getElementById('setup-title')),
                status: text(document.getElementById('setup-status')),
                current: shown('#setup [aria-current=step]').map(text),
                buttons: shown('#setup button').map(text),
                areTabsShown: shown('#tabs').length > 0,
              },
              backupRows: shown('#backup-list li').map(text),
              shortcuts: frame && {
                heading: text(frame.contentDocument.querySelector('h1')),
                keys: frame.contentDocument.querySelectorAll('#board .key').length,
                bridgeCallFromFrame: await refusal(frame.contentWindow.webkit.messageHandlers),
              },
              fetchFromPage: await cspAnswer,
              wirelessState: await HI75Bridge.call('wirelessState'),
              wirelessActions: Object.fromEntries(await Promise.all(['wirelessRefresh', 'wirelessAskForAccess', 'wirelessOpenSettings'].map(
                async (method) => [method, await HI75Bridge.call(method).then(() => 'ACCEPTED', (error) => error.code)]))),
              labState: await HI75Bridge.call('labState'),
              labActions: Object.fromEntries(await Promise.all([['labSetShown', { isOn: true }], ['labSetWrites', { isOn: true }], ['labRun', { experiment: 'Y1' }], ['labCensusStart', {}], ['labCensusStop', {}], ['receiverLighting', { effectId: 1 }], ['labSetBluetoothWrites', { isOn: true }], ['labBluetoothRun', { experiment: 'B1', block: '' }], ['labSetBluetoothLighting', { isOn: true }], ['bluetoothLighting', { effectId: 1 }], ['bluetoothLightingReview', {}]].map(
                async ([method, params]) => [method, await HI75Bridge.call(method, params).then(() => 'ACCEPTED', (error) => error.code)]))),
              unknownMethod: await HI75Bridge.call('khong_co').then(() => 'ACCEPTED', (error) => error),
            });
            """) as? String
        guard let facts, let object = (try? JSONSerialization.jsonObject(with: Data(facts.utf8))) as? [String: Any] else {
            return problems.append("the page could not be inspected")
        }
        report.merge(object) { $1 }
        if object["bridgeMode"] as? String != "native" { problems.append("the page is not using the native bridge") }
        if keyboard.wireless != nil { problems.append("a check must not have the wireless reader") }
        for (method, answer) in object["labActions"] as? [String: String] ?? ["labActions": "missing"] where answer != "read_only" {
            problems.append("a check must be refused \(method), and got: \(answer)")
        }
    }

    /// Clicks the other language and looks at the page and the menu bar again. Nothing is saved.
    private func switchLanguage() async {
        let look = """
            const frame = document.getElementById('shortcuts-frame');
            return JSON.stringify({
              page: document.documentElement.lang,
              tabs: [...document.querySelectorAll('[role=tab]')].filter((el) => el.checkVisibility()).map((el) => el.innerText.trim()),
              shortcutsPage: frame && frame.contentDocument.documentElement.lang,
            });
            """
        func state() async -> [String: Any] {
            var state = ["setting": language.current.rawValue, "menus": menuTitles()] as [String: Any]
            if let page = await evaluate(look) as? String { state["page"] = try? JSONSerialization.jsonObject(with: Data(page.utf8)) }
            return state
        }
        let other: Language = language.current == .vi ? .en : .vi
        let before = await state()
        await evaluate("document.getElementById('lang-\(other.rawValue)').click()")
        if !(await wait(Self.ownReadLimit, until: { self.language.current == other })) {
            problems.append("the page did not report the other language")
        }
        await pause(0.7)
        report["language"] = ["before": before, "after": await state()]
        await takeSnapshot("snapshot-\(other.rawValue).png")
    }

    /// The menu item finds somebody to answer it, and what that does opens the guide.
    private func openSetupFromTheMenu() async {
        let isAnswered = NSApp.target(forAction: #selector(AppDelegate.openSetup(_:)), to: nil, from: nil) is AppDelegate
        page.openSetup()
        await pause(0.3)
        let isShown = await evaluate("return document.getElementById('setup').checkVisibility();") as? Bool
        report["setupFromTheMenu"] = ["isAnswered": isAnswered, "isShown": isShown ?? false]
        if !isAnswered || isShown != true { problems.append("the menu item does not open the setup guide") }
    }

    private func menuTitles() -> [[String]] {
        (NSApp.mainMenu?.items ?? []).map { [$0.title] + ($0.submenu?.items.map(\.title) ?? []) }
    }

    private func takeSnapshot(_ name: String) async {
        do {
            let image = try await page.webView.takeSnapshot(configuration: nil)
            guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                let png = bitmap.representation(using: .png, properties: [:])
            else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.createDirectory(at: options.outputDirectory, withIntermediateDirectories: true)
            try png.write(to: options.outputDirectory.appendingPathComponent(name))
        } catch { problems.append("no snapshot: \(error)") }
    }

    /// Counts the status calls while the page believes it is in view, which is the control, and
    /// then in each situation with the normal pausing rules in charge.
    private func measureVisibility() async {
        let window = page.window
        var phases: [[String: Any]] = []
        func phase(_ name: String) async {
            await pause(1.5) // let the change settle, and a call already on its way finish
            let before = callCounts["status", default: 0]
            await pause(6)
            phases.append([
                "phase": name,
                "statusCallsIn6s": callCounts["status", default: 0] - before,
                "webKitHidden": await evaluate("return window.__hi75Visibility.webKitHidden();") ?? NSNull(),
                "pageHidden": await evaluate("return document.hidden;") ?? NSNull(),
                "windowVisible": window.occlusionState.contains(.visible),
            ])
        }
        await phase("control: always visible")
        page.startFollowingActivity()
        await phase("in view")
        let cover = NSWindow(contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
        cover.isReleasedWhenClosed = false
        cover.backgroundColor = .black
        cover.level = .floating
        cover.orderFrontRegardless()
        await phase("covered")
        cover.orderOut(nil)
        await phase("in view again")
        window.miniaturize(nil)
        await phase("minimized")
        window.deminiaturize(nil)
        await phase("restored")
        report["visibility"] = phases
        report["displayAsleep"] = CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    private func finish() {
        guard !isFinished else { return }
        isFinished = true
        if !scriptErrors.isEmpty { problems.append("the page reported script errors") }
        report["scriptErrors"] = scriptErrors
        report["problems"] = problems
        report["bridgeCalls"] = callCounts
        report["bridgeCallsThatFailed"] = refusals
        report["refusedResources"] = page.schemeHandler.refused.map { ["url": $0.url, "status": $0.status] as [String: Any] }
        report["servedResources"] = page.schemeHandler.servedCount
        do {
            try FileManager.default.createDirectory(at: options.outputDirectory, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                .write(to: options.outputDirectory.appendingPathComponent("report.json"), options: .atomic)
        } catch { problems.append("no report: \(error)") }
        let code: Int32 = problems.isEmpty ? 0 : 1
        keyboard.close { exit(code) } // never in the middle of a transfer
    }

    // MARK: Helpers

    private func describe(_ reply: BridgeService.Reply?) -> Any {
        switch reply {
        case nil: return NSNull()
        case .success(let json): return (try? JSONSerialization.jsonObject(with: Data(json.utf8))) ?? json
        case .failure(let failure): return ["error": ["code": failure.code, "message": failure.message[language.current]]]
        }
    }

    private func pause(_ seconds: TimeInterval) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func wait(_ limit: TimeInterval, until condition: () -> Bool) async -> Bool {
        let deadline = Date(timeIntervalSinceNow: limit)
        while !condition() {
            if Date() >= deadline { return false }
            await pause(0.05)
        }
        return true
    }

    /// Runs one of the fixed scripts above in the page. Only checks do this.
    @discardableResult
    private func evaluate(_ body: String) async -> Any? {
        do { return try await page.webView.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .page) } catch {
            problems.append("a check script failed: \(error)")
            return nil
        }
    }
}

extension SmokeRunner: WKScriptMessageHandler {
    /// In every frame, so errors on the shortcuts page count as well.
    private static let errorHook = WKUserScript(source: """
        (() => {
          const send = (kind, message, source, line) =>
            window.webkit.messageHandlers.\(handlerName).postMessage({ kind, message: String(message), source: String(source || ''), line: line || 0 });
          window.addEventListener('error', (e) => send('error', e.message, e.filename, e.lineno));
          window.addEventListener('unhandledrejection', (e) => send('unhandledrejection', (e.reason && e.reason.message) || e.reason, location.href, 0));
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false)

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        scriptErrors.append(message.body as? [String: Any] ?? ["message": String(describing: message.body)])
    }
}
