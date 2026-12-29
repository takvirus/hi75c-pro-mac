import AppKit
import WebKit
import XCTest

@testable import Hi75AppSupport

/// The pages as they ship, in WebKit, through the store and the policy of the app, and with the
/// simulated keyboard: every text stays where it belongs, and everything it needs is in the app.
@MainActor
final class PageLayoutTests: XCTestCase {
    final class Handler: NSObject, WKURLSchemeHandler {
        let store: ResourceStore
        private(set) var paths: [String] = []
        private(set) var refused: [String] = []
        init(_ root: URL) { store = ResourceStore(root: root) }

        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            let url = task.request.url!
            let answer = store.response(to: url)
            if answer.status == 200 { paths.append(url.path) } else { refused.append(url.absoluteString) }
            task.didReceive(HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!)
            task.didReceive(answer.body)
            task.didFinish()
        }
        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
    }

    private struct Measured: Decodable {
        struct Header: Decodable { let height: Double; let isOneLine: Bool }
        struct Text: Decodable { let kind: String; let text: String; let lines: Int; let over: Double; let `where`: String }
        let header: Header
        let sideways: Int
        let touching: [String]
        let texts: [Text]
    }

    struct Page {
        let web: WKWebView
        let handler: Handler

        @MainActor
        func run<T: Decodable>(_ type: T.Type, _ code: String, _ arguments: [String: Any] = [:]) async throws -> T {
            let reply = try await web.callAsyncJavaScript("return JSON.stringify(await (async () => { \(code) })())", arguments: arguments, contentWorld: .page)
            return try JSONDecoder().decode(type, from: Data(try XCTUnwrap(reply as? String, code).utf8))
        }
    }

    private var folder: TemporaryFolder!
    private static let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    override func setUp() async throws { folder = try TemporaryFolder() }

    private func open(_ language: String) async throws -> Page { try await Self.open(language, in: folder) }

    /// `script` runs before the page's own.
    static func open(_ language: String, in folder: TemporaryFolder, script: String = "") async throws -> Page {
        _ = NSApplication.shared
        let root = folder.url.appendingPathComponent("ui")
        let copy = Process()
        copy.executableURL = URL(fileURLWithPath: "/bin/bash")
        copy.arguments = [package.appendingPathComponent("Scripts/copy-ui.sh").path, root.path]
        try copy.run()
        copy.waitUntilExit()
        XCTAssertEqual(copy.terminationStatus, 0)

        let handler = Handler(root)
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(handler, forURLScheme: AppOrigin.scheme)
        // All network traffic goes to a port nobody listens on.
        configuration.websiteDataStore = .nonPersistent()
        configuration.websiteDataStore.proxyConfigurations = [ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: 9))]
        let watch = "window.top.refusals ??= []; addEventListener('securitypolicyviolation', (e) => window.top.refusals.push(`${e.effectiveDirective} ${e.blockedURI}`));"
        configuration.userContentController.addUserScript(WKUserScript(source: watch, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        if !script.isEmpty { configuration.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true)) }
        // The size the window opens with, less the title bar it does not have here.
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1100, height: 760), configuration: configuration)
        web.load(URLRequest(url: URL(string: "hi75://app/index.html?lang=\(language)")!))
        let page = Page(web: web, handler: handler)
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(100))
            if (try? await page.run(Bool.self, "return Boolean(window.HI75Bridge?.mock && document.querySelector('.tab'))")) == true { break }
        }
        let layout = try String(contentsOf: package.deletingLastPathComponent().appendingPathComponent("hi75c-app-ui/tools/layout.js"), encoding: .utf8)
        _ = try await page.run(Bool.self, layout + "\nawait HI75Layout.settle(); return true")
        return page
    }

    /// Where the badges take a second line, in both languages: a hint, or a fourth tab, is there too.
    private static let twoLines: Set<String> = [
        "lighting, Windows mode", "lighting, Bluetooth, without the permission", "lab", "dialog: experiments", "dialog: receiver",
    ]

    private func measureEverything(_ language: String) async throws {
        let page = try await open(language)
        let states = try await page.run([String].self, "return Object.keys(HI75Layout.STATES)")
        XCTAssertGreaterThan(states.count, 30, "control")
        var measured: [String: Int] = [:]
        for state in states {
            let looks = try await page.run([Measured].self, "const more = await HI75Layout.STATES[state](); return [HI75Layout.measure(), ...(more || [])]", ["state": state])
            for look in looks {
                XCTAssertEqual(look.header.isOneLine, !Self.twoLines.contains(state), "\(language), \(state): the header")
                XCTAssertEqual(look.header.height, look.header.isOneLine ? 52 : 57, "\(language), \(state): the header")
                XCTAssertEqual(look.sideways, 0, "\(language), \(state): it scrolls sideways")
                XCTAssertEqual(look.touching, [], "\(language), \(state): a legend touches its mark")
                for text in look.texts {
                    measured[text.kind, default: 0] += 1
                    XCTAssertEqual(text.over, 0, "\(language), \(state): “\(text.text)” is out of \(text.where)")
                    let mayWrap = text.kind == "texts" || text.where == "h2." && state == "calibration"
                    if !mayWrap { XCTAssertEqual(text.lines, 1, "\(language), \(state): “\(text.text)” wraps") }
                }
            }
        }
        print("layout, \(language): \(states.count) states,", measured.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        for kind in ["header", "headings", "legends", "buttons", "texts"] { XCTAssertGreaterThan(measured[kind] ?? 0, 100, "control: \(kind)") }

        // The font is ours, in both pages, without a network and without a refusal by the policy.
        let fonts = try await page.run([String].self, """
            const inner = document.getElementById('shortcuts-frame').contentWindow;
            await inner.document.fonts.ready;
            return [window, inner].flatMap((w) => [
              String(w.document.fonts.check('600 16px "Be Vietnam Pro"')),
              ...['h2', '.key'].map((s) => w.getComputedStyle(w.document.querySelector(s)).fontFamily.split(',')[0]),
              ...[...w.document.fonts].filter((f) => f.status === 'error').map((f) => f.weight)]);
            """)
        XCTAssertEqual(fonts, ["true", "\"Be Vietnam Pro\"", "\"Be Vietnam Pro\"", "true", "\"Be Vietnam Pro\"", "\"Be Vietnam Pro\""])
        let served = Set(page.handler.paths.filter { $0.hasSuffix(".woff2") })
        XCTAssertTrue(served.isSuperset(of: [400, 500, 600].map { "/fonts/be-vietnam-pro-latin-\($0)-normal.woff2" }), "\(served)")
        XCTAssertEqual(page.handler.refused, [])
        let refusals = "await new Promise((r) => setTimeout(r, 100)); return window.refusals"
        let before = try await page.run([String].self, refusals)
        XCTAssertEqual(before, [])

        // Controls: a legend that is too wide is seen, and so is something the policy refuses.
        let wide = try await page.run(Measured.self, """
            await HI75Layout.STATES['lighting, cable']();
            const key = [...document.querySelectorAll('.main.word')].find((el) => el.checkVisibility()); key.textContent = 'Backspace and more'; return HI75Layout.measure()
            """)
        XCTAssertEqual(wide.texts.filter { $0.over > 0 }.map(\.text), ["Backspace and more"])
        let after = try await page.run([String].self, "const i = document.createElement('img'); i.src = 'https://example.invalid/a.png'; document.body.append(i); " + refusals)
        XCTAssertEqual(after, Array(repeating: "img-src https://example.invalid/a.png", count: 2), "once by the page's policy, once by the app's")
    }

    func testEveryTextFitsInVietnamese() async throws { try await measureEverything("vi") }
    func testEveryTextFitsInEnglish() async throws { try await measureEverything("en") }
}
