import Foundation

/// Read-only access to the files under one folder, addressed by `hi75://app/…` URLs.
/// Everything that is not a plain file inside that folder is a 404.
public struct ResourceStore: Sendable {
    public struct File: Equatable, Sendable {
        public let url: URL
        public let mimeType: String
    }

    public struct Response: Sendable {
        public let status: Int
        public let headers: [String: String]
        public let body: Data
    }

    /// A file type that is not listed is not served; `ResourceStoreTests` goes red if the UI
    /// starts to ship one.
    static let mimeTypes = [
        "html": "text/html; charset=utf-8",
        "css": "text/css; charset=utf-8",
        "js": "text/javascript; charset=utf-8",
        "json": "application/json; charset=utf-8",
        "svg": "image/svg+xml",
        "png": "image/png",
        "jpg": "image/jpeg",
        "webp": "image/webp",
        "ico": "image/x-icon",
        "woff2": "font/woff2",
    ]

    /// What a bundled page may load: its own files, and the two Google Fonts hosts.
    /// 'unsafe-inline' is for the `onload` attribute on the font stylesheet.
    static let contentSecurityPolicy = [
        "default-src 'none'",
        "script-src \(AppOrigin.scheme): 'unsafe-inline'",
        "style-src \(AppOrigin.scheme): 'unsafe-inline' https://fonts.googleapis.com",
        "font-src \(AppOrigin.scheme): https://fonts.gstatic.com",
        "img-src \(AppOrigin.scheme): data:",
        "frame-src \(AppOrigin.scheme):",
        "connect-src 'none'", "object-src 'none'", "base-uri 'none'", "form-action 'none'",
    ].joined(separator: "; ")

    private let root: URL

    public init(root: URL) { self.root = root.resolvingSymlinksInPath() }

    public func response(to url: URL) -> Response {
        guard let file = file(for: url), let body = try? Data(contentsOf: file.url) else {
            return Response(status: 404, headers: ["Content-Type": "text/plain", "Content-Length": "0"], body: Data())
        }
        return Response(
            status: 200,
            headers: [
                "Content-Type": file.mimeType, "Content-Length": String(body.count),
                "Content-Security-Policy": Self.contentSecurityPolicy,
                "X-Content-Type-Options": "nosniff", "Cache-Control": "no-store",
            ],
            body: body)
    }

    /// Nil for anything that must not be served.
    func file(for url: URL) -> File? {
        guard AppOrigin.contains(url) else { return nil }
        return file(atEncodedPath: url.path(percentEncoded: true))
    }

    /// `path` is the still percent-encoded path of a URL. It is split before it is decoded, so
    /// an encoded slash cannot create new components, and it is decoded only once.
    func file(atEncodedPath path: String) -> File? {
        guard path.hasPrefix("/") else { return nil }
        var target = root
        for part in path.dropFirst().split(separator: "/", omittingEmptySubsequences: false) {
            guard let name = part.removingPercentEncoding, Self.isPlainName(name) else { return nil }
            target.appendPathComponent(name)
        }
        guard let mimeType = Self.mimeTypes[target.pathExtension.lowercased()] else { return nil }

        // A link may point elsewhere inside the folder, never out of it.
        let resolved = target.resolvingSymlinksInPath()
        guard resolved.pathComponents.starts(with: root.pathComponents),
            (try? resolved.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        else { return nil }
        return File(url: resolved, mimeType: mimeType)
    }

    /// Hidden files are out too, and with them `.` and `..`.
    private static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains { "/\\\0".contains($0) }
    }
}
