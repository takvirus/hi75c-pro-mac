import JavaScriptCore
import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

final class AppSupportTests: XCTestCase {
    func testLaunchOptions() throws {
        var plain = try LaunchOptions(arguments: [])
        XCTAssertNil(plain.smoke)
        XCTAssertFalse(plain.isDeveloper)
        plain = try LaunchOptions(arguments: ["-AppleLanguages", "(vi)", "-NSFlag", "--dev"])
        XCTAssertTrue(plain.isDeveloper)
        let smoke = try XCTUnwrap(LaunchOptions(arguments: ["--smoke", "/tmp/a", "--smoke-tab", "backups"]).smoke)
        XCTAssertEqual(smoke.outputDirectory.path, "/tmp/a")
        XCTAssertEqual(smoke.tab, .backups)
        XCTAssertFalse(smoke.measuresVisibility)
        XCTAssertEqual(try LaunchOptions(arguments: ["--smoke", "/tmp/a", "--smoke-tab", "keyboard"]).smoke?.tab, .keyboard)
        XCTAssertEqual(try LaunchOptions(arguments: ["--smoke", "/tmp/a", "--smoke-tab", "lab"]).smoke?.tab, .lab)
        XCTAssertNil(smoke.language)
        for language in Language.allCases {
            XCTAssertEqual(
                try LaunchOptions(arguments: ["--smoke", "/tmp/a", "--smoke-language", language.rawValue]).smoke?.language, language)
        }
        for step in SetupStep.allCases {
            let options = try LaunchOptions(arguments: ["--smoke", "/tmp/a", "--smoke-setup", step.rawValue, "--smoke-small"]).smoke
            XCTAssertEqual([options?.setupStep == step, options?.isSmall], [true, true])
        }
        XCTAssertNil(smoke.setupStep)
        XCTAssertFalse(smoke.isSmall)
        for bad in [["--smoke-setup", "welcome"], ["--smoke-small"], ["--smoke", "/tmp/a", "--smoke-setup"], ["--smoke", "/tmp/a", "--smoke-setup", "x"],
            ["--smoke", "/tmp/a", "--smoke-setup", "welcome", "--smoke-tab", "backups"], ["--smoke"], ["--smoke", "--dev"], ["--smok", "/tmp/a"], ["smoke"], ["--smoke-tab", "backups"],
            ["--smoke-visibility"], ["--smoke-language", "en"], ["--smoke", "/tmp/a", "--smoke-language", "fr"], ["--smoke", "/tmp/a", "--smoke-language"],
            ["--smoke", "/tmp/a", "--smoke-tab", "light"], ["--smoke", "/tmp/a", "--smoke-tab"]] {
            XCTAssertThrowsError(try LaunchOptions(arguments: bad), "\(bad)")
        }
    }

    func testPagePausesWhenNobodyIsLooking() {
        XCTAssertFalse(PageActivity().shouldPause)
        let changes: [(String, (inout PageActivity) -> Void)] = [
            ("hidden or covered", { $0.isWindowVisible = false }),
            ("minimized", { $0.isWindowMinimized = true }),
            ("display asleep", { $0.areScreensAsleep = true }),
        ]
        for (name, change) in changes {
            var activity = PageActivity()
            change(&activity)
            XCTAssertTrue(activity.shouldPause, name)
        }
        // Nothing else counts, in particular not that another app is in front.
        XCTAssertEqual(
            Mirror(reflecting: PageActivity()).children.map(\.label),
            ["isWindowVisible", "isWindowMinimized", "areScreensAsleep"])
    }

    /// The script on a stand-in for the page, where WebKit's own answer can be set at will.
    func testPageSeesItselfHiddenWhenTheAppSaysSo() throws {
        let page = try XCTUnwrap(JSContext())
        page.exceptionHandler = { XCTFail("\($1!)") }
        page.evaluateScript("""
            var webKit = false, events = [];
            class Event { constructor(type) { this.type = type; } stopImmediatePropagation() { this.stopped = true; } }
            class Document {
              constructor() { this.listeners = []; }
              get hidden() { return webKit; }
              addEventListener(type, listener) { this.listeners.push(listener); }
              dispatchEvent(event) { for (const l of this.listeners) if (!event.stopped) l(event); }
            }
            var window = this, document = new Document();
            """)
        page.evaluateScript(PageVisibility.followWebKit.script)
        page.evaluateScript("document.addEventListener('visibilitychange', () => events.push(document.visibilityState));")
        func set(webKitHidden: Bool) {
            page.evaluateScript("webKit = \(webKitHidden); document.dispatchEvent(new Event('visibilitychange'));")
        }
        func isHidden() -> Bool { page.evaluateScript("document.hidden").toBool() }

        XCTAssertFalse(isHidden())
        page.evaluateScript(PageVisibility.paused.command)
        XCTAssertTrue(isHidden(), "in view, but the app says pause")
        set(webKitHidden: true) // covered as well: nothing changes for the page
        set(webKitHidden: false)
        page.evaluateScript(PageVisibility.paused.command)
        page.evaluateScript(PageVisibility.followWebKit.command)
        XCTAssertFalse(isHidden())
        set(webKitHidden: true)
        XCTAssertTrue(isHidden(), "WebKit's own answer still counts")
        page.evaluateScript(PageVisibility.alwaysVisible.command)
        XCTAssertFalse(isHidden())
        XCTAssertEqual(page.evaluateScript("events.join()").toString(), "hidden,visible,hidden,visible")
    }

    func testOnlyOneInstanceHoldsTheLock() throws {
        let folder = try TemporaryFolder()
        var first: InstanceLock.Outcome? = InstanceLock.acquire(in: folder.url, build: "", isApp: { _ in true })
        guard case .acquired = first else { return XCTFail("first: \(first!)") }
        guard case .heldByAnother = InstanceLock.acquire(in: folder.url, build: "", isApp: { _ in true }) else { return XCTFail("second got in") }
        first = nil
        guard case .acquired = InstanceLock.acquire(in: folder.url, build: "", isApp: { _ in true }) else { return XCTFail("not released") }
        let file = folder.url.appendingPathComponent("file")
        try Data().write(to: file)
        guard case .unavailable = InstanceLock.acquire(in: file, build: "", isApp: { _ in true }) else { return XCTFail("a file is not a folder") }
    }
}
