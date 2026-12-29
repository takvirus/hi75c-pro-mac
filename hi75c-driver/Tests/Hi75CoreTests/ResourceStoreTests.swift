import XCTest

@testable import Hi75AppSupport

final class ResourceStoreTests: XCTestCase {
    private var folder: TemporaryFolder!
    private var root: URL { folder.url.appendingPathComponent("ui") }

    override func setUpWithError() throws { folder = try TemporaryFolder() }

    /// Lays the UI out exactly as make-app.sh does.
    private func copyShippedUI() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Scripts/copy-ui.sh")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path, root.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    private func response(_ url: String) throws -> ResourceStore.Response {
        ResourceStore(root: root).response(to: try XCTUnwrap(URL(string: url), url))
    }

    /// The list comes from the folder, so a new kind of file without a MIME type goes red.
    func testEveryShippedFileIsServedWithItsType() throws {
        try copyShippedUI()
        let expected = ["html": "text/html", "css": "text/css", "js": "text/javascript", "woff2": "font/woff2"]
        var served: Set<String> = []
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
            let file = root.appendingPathComponent(path)
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let encoded = try XCTUnwrap(path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed))
            let reply = try response("hi75://app/" + encoded)
            XCTAssertEqual(reply.status, 200, path)
            let type = reply.headers["Content-Type"]?.components(separatedBy: ";")[0]
            XCTAssertEqual(type, try XCTUnwrap(expected[file.pathExtension], "no expected type for \(path)"), path)
            XCTAssertEqual(reply.body, try Data(contentsOf: file), path)
            XCTAssertNotNil(reply.headers["Content-Security-Policy"], path)
            served.insert(path)
        }
        // Control: the scan saw both pages, and nothing meant for development.
        XCTAssertTrue(served.isSuperset(of: [
            "index.html", "app.js", "bridge.js", "effects.js", "style.css",
            "shortcuts/index.html", "shortcuts/app.js", "shortcuts/data.js", "shortcuts/style.css", "fonts/fonts.css", "fonts/be-vietnam-pro-latin-400-normal.woff2",
        ]), "\(served)")
        XCTAssertEqual(served.filter { $0.hasSuffix(".mjs") || $0.contains("/.") || $0.hasPrefix(".") }, [])
    }

    func testBadPathsAreNotServed() throws {
        let files = FileManager.default
        try files.createDirectory(at: root.appendingPathComponent("shortcuts"), withIntermediateDirectories: true)
        // Each target exists and has a servable type, so only the path rules can refuse it.
        let good = ["ui/index.html", "ui/shortcuts/index.html", "ui/.hidden.js", "ui/notes.txt", "secret.html", "ui-other.html"]
        for path in good { try Data("x".utf8).write(to: folder.url.appendingPathComponent(path)) }
        try files.createDirectory(at: root.appendingPathComponent("folder.html"), withIntermediateDirectories: true)
        try files.createDirectory(at: folder.url.appendingPathComponent("ui-sibling"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.url.appendingPathComponent("ui-sibling/a.html"))
        func link(_ name: String, to target: String) throws {
            try files.createSymbolicLink(atPath: root.appendingPathComponent(name).path, withDestinationPath: target)
        }
        try link("escape.html", to: "../secret.html")
        try link("absolute.html", to: folder.url.appendingPathComponent("secret.html").path)
        try link("sibling", to: "../ui-sibling") // shares the prefix "ui" with the root
        try link("dangling.html", to: "nowhere.html")
        try link("inside.html", to: "index.html")

        let store = ResourceStore(root: root)
        let secret = folder.url.appendingPathComponent("secret.html").path
        let bad = [
            "/../secret.html", "/shortcuts/../../secret.html", "/shortcuts/../index.html", "/./index.html",
            "/%2e%2e/secret.html", "/%2E%2E/secret.html", "/.%2e/secret.html", "/shortcuts/%2e%2e/index.html",
            "/%252e%252e/secret.html", "/..%2fsecret.html", "/shortcuts%2findex.html", "/..%5csecret.html",
            "/" + secret, secret, "/%2f" + secret.dropFirst(), "secret.html", "",
            "/escape.html", "/absolute.html", "/sibling/a.html", "/dangling.html",
            "/", "/shortcuts", "/shortcuts/", "/folder.html", "/index.html/",
            "/missing.html", "/index.html%00.js", "/index.html%00", "/%ff.html",
            "/.hidden.js", "/notes.txt", "/index",
        ]
        for path in bad { XCTAssertNil(store.file(atEncodedPath: path), path) }
        for path in ["/index.html", "/shortcuts/index.html", "/inside.html", "/%69ndex.html"] { // controls
            XCTAssertNotNil(store.file(atEncodedPath: path), path)
        }

        for url in ["file:///index.html", "https://app/index.html", "hi75://other/index.html", "hi75:///index.html",
            "hi75://app:80/index.html", "hi75://user@app/index.html", "hi75:index.html", "hi75://app"] {
            XCTAssertEqual(try response(url).status, 404, url)
        }
        XCTAssertEqual(try response("hi75://app/missing.html").status, 404)
        XCTAssertEqual(try response("hi75://app/index.html?a=/../x#y").status, 200)
    }

    func testNavigationStaysInTheAppOrGoesToTheBrowser() throws {
        func decide(_ url: String, replacesPage: Bool, isLink: Bool) throws -> NavigationPolicy {
            .decide(try XCTUnwrap(URL(string: url)), replacesPage: replacesPage, isLink: isLink)
        }
        for replacesPage in [true, false] {
            for isLink in [true, false] {
                XCTAssertEqual(
                    try decide("hi75://app/shortcuts/index.html#x", replacesPage: replacesPage, isLink: isLink), .allow)
                XCTAssertEqual(
                    try decide("https://example.com/", replacesPage: replacesPage, isLink: isLink),
                    replacesPage || isLink ? .openInBrowser : .refuse)
                for url in ["file:///etc/passwd", "javascript:alert(1)", "data:text/html,x", "about:blank",
                    "hi75://evil/index.html", "ftp://example.com/", "shortcuts://run", "x-apple.systempreferences:"] {
                    XCTAssertEqual(try decide(url, replacesPage: replacesPage, isLink: isLink), .refuse, url)
                }
            }
        }
        XCTAssertEqual(NavigationPolicy.decide(nil, replacesPage: true, isLink: true), .refuse)
    }
}
