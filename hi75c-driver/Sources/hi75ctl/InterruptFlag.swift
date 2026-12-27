import Foundation

/// Remembers that Ctrl-C was pressed, so `watch` can finish its current read and close
/// the device instead of dying in the middle of a transfer.
final class InterruptFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false
    private var source: DispatchSourceSignal?

    var isRaised: Bool { lock.withLock { raised } }

    func install() {
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.raised = true }
        }
        source.resume()
        self.source = source
    }
}
