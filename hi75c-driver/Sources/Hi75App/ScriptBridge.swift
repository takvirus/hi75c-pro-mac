import Hi75AppSupport
import WebKit

/// `window.webkit.messageHandlers.hi75`: passes messages to `BridgeService` and replies on the
/// main thread. All checks and all errors are the service's.
final class ScriptBridge: NSObject, WKScriptMessageHandlerWithReply {
    static let name = "hi75"

    private let service: BridgeService
    /// Sees the method name and the outcome of every call. For checks.
    var onReply: ((String, BridgeService.Reply) -> Void)?

    init(service: BridgeService) { self.service = service }

    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        let origin = message.frameInfo.securityOrigin
        let sender = BridgeSender(
            isMainFrame: message.frameInfo.isMainFrame, scheme: origin.protocol, host: origin.host, port: origin.port)
        let method = (message.body as? [String: Any])?["method"] as? String ?? "?"
        service.submit(message.body, from: sender) { reply in
            DispatchQueue.main.async {
                self.onReply?(method, reply)
                switch reply {
                case .success(let json): replyHandler(json, nil)
                case .failure(let failure): replyHandler(nil, failure.json)
                }
            }
        }
    }

    func close(completion: @escaping @MainActor @Sendable () -> Void) {
        service.close { DispatchQueue.main.async { completion() } }
    }
}
