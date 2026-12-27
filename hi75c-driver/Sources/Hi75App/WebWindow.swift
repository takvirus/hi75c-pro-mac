import AppKit
import Hi75AppSupport
import Hi75Core
import Hi75USB
import Network
import WebKit

/// The one window: a web view that shows the bundled pages and nothing else.
@MainActor
final class WebWindow: NSObject {
    static let smallestSize = NSSize(width: 720, height: 560)

    let window: NSWindow
    let webView: WKWebView
    let bridge: ScriptBridge
    let schemeHandler: SchemeHandler
    /// Called once per load of the main page. For checks.
    var onLoad: ((Error?) -> Void)?

    /// Reads the wireless keyboard, and writes to it over the 2.4G receiver. There is none in a check.
    let wireless: WirelessMonitor?
    private let language: LanguageSetting
    private let setup: SetupSetting
    private let isSmoke: Bool
    private var hasLoaded = false
    private var activityMonitor: ActivityMonitor?

    /// `smoke` observes the page in a check; see `SmokeRunner`. `reopen` quits the app and opens it again.
    init(
        language: LanguageSetting, setup: SetupSetting, experiments: ExperimentsSetting, isDeveloper: Bool = false,
        smoke: (script: WKUserScript, handler: WKScriptMessageHandler, name: String)? = nil,
        reopen: @escaping @Sendable () -> Void = {}
    ) {
        self.language = language
        self.setup = setup
        isSmoke = smoke != nil
        let resources = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        schemeHandler = SchemeHandler(store: ResourceStore(root: resources.appendingPathComponent("ui", isDirectory: true)))
        // The only places that decide what a check may ask of the keyboard.
        wireless = smoke == nil ? WirelessSystem.monitor(experiments) : nil
        bridge = ScriptBridge(service: BridgeService(
            controller: SystemKeyboard.controller(isCheck: smoke != nil), access: smoke == nil ? .full : .readOnly,
            wireless: wireless, language: language, setup: setup, openSettings: WirelessSystem.openSettings, reopen: reopen))

        let configuration = WKWebViewConfiguration()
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

    private func loadPage() { webView.load(URLRequest(url: AppOrigin.start(in: language.current, setup: setup.current))) }

    /// Opens the setup guide on the page; see `hi75Event` in app.js. Nothing while the page is loading.
    func openSetup() { webView.evaluateJavaScript("window.hi75Event && window.hi75Event({ type: 'setup' })", completionHandler: nil) }

    func show() {
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(webView)
        NSApp.activate()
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

    func closeBridge(completion: @escaping @MainActor @Sendable () -> Void) { bridge.close(completion: completion) }

    private func loadEnded(_ error: Error?) {
        activityMonitor?.report()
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
