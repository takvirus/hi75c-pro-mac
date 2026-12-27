import Foundation

/// What this app read last over one connection of the 2.4G receiver: from plugging it in to pulling it
/// out. The device itself is opened for each job and closed after it, so the connection is told by
/// the id the system gave the very device that was opened. A receiver that is plugged in again gets
/// another id, until the next start of the Mac.
///
/// SAFETY: the block in here may be the first of the two reads of a `ReceiverBaseline`, and never the
/// second. The app gets one from `of(_:known:)` alone, so what was read over one connection cannot be
/// looked up over another; `SafetyTests` pins that. `WirelessMonitor` lets go of it when the receiver is
/// gone, cannot be opened or may no longer be read.
final class ReceiverConnection {
    private let id: UInt64?
    /// The newest whole read. Nil when anything came after it that was not one: a read that failed or
    /// came in part, or a packet of a write.
    private(set) var newest: ReceiverBlock?

    /// Knows nothing yet.
    init(id: UInt64?) { self.id = id }

    /// `known`, if the channel belongs to it, or else a new one that knows nothing. Without an id no
    /// two channels belong together.
    static func of(_ channel: ReceiverChannel, known: ReceiverConnection?) -> ReceiverConnection {
        if let known, let id = channel.connectionID, known.id == id { return known }
        return ReceiverConnection(id: channel.connectionID)
    }

    /// Whatever a read brought: its block, or nil.
    func hasRead(_ block: ReceiverBlock?) { newest = block }

    /// Before a packet goes out: what was read before it says nothing about the time after it.
    func willWrite() { newest = nil }
}
