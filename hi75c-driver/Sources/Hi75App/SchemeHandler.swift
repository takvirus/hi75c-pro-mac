import Hi75AppSupport
import WebKit

/// Serves the bundled pages. Requests are answered before `start` returns, so there is never
/// one left to stop.
final class SchemeHandler: NSObject, WKURLSchemeHandler {
    private let store: ResourceStore
    private(set) var refused: [(url: String, status: Int)] = []
    private(set) var servedCount = 0

    init(store: ResourceStore) { self.store = store }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
        let answer = store.response(to: url)
        if answer.status == 200 { servedCount += 1 } else { refused.append((url.absoluteString, answer.status)) }
        guard let response = HTTPURLResponse(
            url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)
        else { return task.didFailWithError(URLError(.badServerResponse)) }
        task.didReceive(response)
        task.didReceive(answer.body)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}
