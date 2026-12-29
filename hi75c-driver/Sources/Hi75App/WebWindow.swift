import AppKit
import Hi75AppSupport
import Hi75Core
import Network
import WebKit

/// The one window: a web view that shows the bundled pages and nothing else. With the item in the menu
/// bar the app goes on without it, and makes a new one when it is wanted again; see `letGo`.
@MainActor
final class WebWindow: NSObject {
    static let smallestSize = NSSize(width: 720, height: 560)

    let window: NSWindow
    let webView: WKWebView
    let bridge: ScriptBridge
    let schemeHandler: SchemeHandler
    /// Called once per load of the main page. For checks.
    var onLoad: ((Error?) -> Void)?

    /// The user closed the window, or the app did.
    var onClose: () -> Void = {}
    /// Something that this page did not ask for is being written. It asks for nothing meanwhile, and looks
    /// at the keyboard again when that is over.
    var isWrittenElsewhere = false { didSet { if isWrittenElsewhere != oldValue { tellWriting() } } }

    private let service: BridgeService
    private let wireless: WirelessMonitor?
    private let language: LanguageSetting
    private let setup: SetupSetting
    private let isSmoke: Bool
    private var hasLoaded = false
    private var activityMonitor: ActivityMonitor?
    private(set) var isClosed = false
    /// Counts the closings and the showings: one that comes later undoes the one before it.
    private var turn = 0

    /// Where the pages keep what they keep, which is the filter of the shortcuts page. WebKit's usual place
    /// belongs to the app for as long as it runs, and with it the process that WebKit has for the network;
    /// this one goes away with the window. Up to 0.15 it was the usual one, and that filter is chosen anew once.
    private static let ownStore = UUID(uuidString: "7C1B0F52-93C4-4B7A-9A5E-2D6A7C75C075")!

    /// `smoke` observes the page in a check; see `SmokeRunner`.
    init(
        keyboard: KeyboardSide, language: LanguageSetting, setup: SetupSetting, isDeveloper: Bool = false,
        smoke: (script: WKUserScript, handler: WKScriptMessageHandler, name: String)? = nil
    ) {
        self.language = language
        self.setup = setup
        isSmoke = smoke != nil
        let resources = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        schemeHandler = SchemeHandler(store: ResourceStore(root: resources.appendingPathComponent("ui", isDirectory: true)))
        wireless = keyboard.wireless
        service = keyboard.service
        bridge = ScriptBridge(service: keyboard.service)

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.ownStore)
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: AppOrigin.scheme)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let content = configuration.userContentController
        content.addScriptMessageHandler(bridge, contentWorld: .page, name: ScriptBridge.name)
        let visibility: PageVisibility = smoke == nil ? .followWebKit : .alwaysVisible
        content.addUserScript(WKUserScript(source: visibility.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let smoke {
            content.add(smoke.handler, name: smoke.name)
            content.addUserScript(smoke.script)
            // Leaves no trace on disk, and sends all network traffic to a port nobody listens on.
            configuration.websiteDataStore = .nonPersistent()
            configuration.websiteDataStore.proxyConfigurations = [
                ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: 9))
            ]
        }

        let frame = NSRect(x: 0, y: 0, width: 1100, height: 760)
        webView = WKWebView(frame: frame, configuration: configuration)
        webView.isInspectable = isDeveloper
        window = NSWindow(
            contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        window.delegate = self
        window.title = AppDelegate.appName
        window.contentMinSize = Self.smallestSize
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.isRestorable = false // the frame is remembered below; there is nothing else to restore
        window.tabbingMode = .disallowed
        window.center()
        if !isSmoke {
            let name = "MainWindow"
            window.setFrameUsingName(name)
            window.setFrameAutosaveName(name)
            startFollowingActivity()
        }
        loadPage()
    }

    private func loadPage() {
        service.pageIsGone() // the one there was, if any
        webView.load(URLRequest(url: AppOrigin.start(in: language.current, setup: setup.current)))
    }

    /// Opens the setup guide on the page; see `hi75Event` in app.js. Nothing while the page is loading.
    func openSetup() { webView.evaluateJavaScript("window.hi75Event && window.hi75Event({ type: 'setup' })", completionHandler: nil) }

    /// The user is back from another app, perhaps from System Settings.
    func appBecameActive() { webView.evaluateJavaScript("window.hi75Event && window.hi75Event({ type: 'active' })", completionHandler: nil) }

    func show() {
        turn += 1 // it may be on its way out
        if isClosed {
            isClosed = false
            activityMonitor?.report()
        }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(webView)
        NSApp.activate()
    }

    // MARK: The end of a window the app goes on without

    /// How long the page may take to be done with what was chosen on it: two changes over Bluetooth, and some.
    private static let longestWait: TimeInterval = 30

    /// Waits until the page has nothing more to write, and then lets go of all there is of WebKit.
    /// `completion` is not called when the window is shown again before that; it is told whether something
    /// that was chosen on the page is lost with it.
    ///
    /// A write that is on its way is `BridgeService`'s, and ends there whatever happens here. What the page
    /// still keeps to itself, a second choice made during a write, is why the page is asked.
    func letGo(completion: @escaping (_ hasLostAChoice: Bool) -> Void) {
        turn += 1
        wireless?.setVisible(false)
        let current = turn
        let end = { [weak self] (isSettled: Bool) in
            guard let self, turn == current else { return }
            dispose()
            let hadChoices = service.pageIsGone()
            completion(hadChoices && !isSettled)
        }
        webView.callAsyncJavaScript("if (window.hi75Settled) await window.hi75Settled()", arguments: [:], in: nil, in: .page) { result in
            if case .success = result { end(true) } else { end(false) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longestWait) { end(false) }
    }

    /// Another window takes its place, on another keyboard side. Not closed: that may end the app.
    func discard() {
        isClosed = true
        dispose()
        window.orderOut(nil)
    }

    private func dispose() {
        turn += 1
        activityMonitor?.stop()
        activityMonitor = nil
        wireless?.setVisible(false)
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        let content = webView.configuration.userContentController
        content.removeAllScriptMessageHandlers()
        content.removeAllUserScripts()
        window.delegate = nil
        window.contentView = nil
        window.setFrameAutosaveName("") // free for the next one
    }

    private func tellWriting() {
        webView.evaluateJavaScript("window.hi75Event && window.hi75Event({ type: 'writing', isOn: \(isWrittenElsewhere) })", completionHandler: nil)
    }

    func startFollowingActivity() {
        let monitor = ActivityMonitor(window: window) { [webView, wireless] shouldPause in
            wireless?.setVisible(!shouldPause)
            let visibility: PageVisibility = shouldPause ? .paused : .followWebKit
            webView.evaluateJavaScript(visibility.command, completionHandler: nil)
        }
        activityMonitor = monitor
        monitor.report()
    }

    private func loadEnded(_ error: Error?) {
        activityMonitor?.report()
        if isWrittenElsewhere { tellWriting() }
        onLoad?(error)
        guard let error, !isSmoke else { return }
        showAlert(.critical, AppStrings.pageNotLoaded, AppStrings.pageNotLoadedDetail(LocalizedText(describing: error)))
    }

    func showAlert(_ style: NSAlert.Style, _ title: LocalizedText, _ detail: LocalizedText) {
        let language = language.current
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title[language]
        alert.informativeText = detail[language]
        alert.addButton(withTitle: AppStrings.close[language])
        alert.beginSheetModal(for: window)
    }
}

extension WebWindow: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        isClosed = true
        onClose()
    }
}

extension WebWindow: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        let policy = NavigationPolicy.decide(
            action.request.url, replacesPage: action.targetFrame?.isMainFrame ?? true,
            isLink: action.navigationType == .linkActivated)
        // A new window is refused here as well; `createWebViewWith` sees only what is allowed.
        decisionHandler(policy == .allow && !action.shouldPerformDownload && action.targetFrame != nil ? .allow : .cancel)
        if policy == .openInBrowser, let url = action.request.url, !isSmoke { NSWorkspace.shared.open(url) }
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
    ) {
        // Never a download. WebKit hides the status of a custom scheme here; see `didFinish`.
        decisionHandler(response.canShowMIMEType ? .allow : .cancel)
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? { nil }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // For WebKit a 404 is a page like any other, only empty.
        let isMissing = schemeHandler.refused.contains { $0.url == webView.url?.absoluteString }
        hasLoaded = !isMissing
        loadEnded(isMissing ? URLError(.fileDoesNotExist) : nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { loadEnded(error) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        // A link that went to the browser instead ends up here too, with the page still in place.
        if !hasLoaded { loadEnded(error) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if isSmoke { loadEnded(URLError(.cannotLoadFromNetwork)) } else { loadPage() }
    }
}
