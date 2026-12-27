import Foundation

/// The clock and the keys, as everything on the wireless queue sees them.
struct WirelessRest {
    let now: () -> TimeInterval
    /// Nothing pressed, and nothing for a while; see `WirelessMonitor.quietTime`.
    let isQuiet: () -> Bool
    let isAnyKeyDown: () -> Bool
}

/// One read of the config over the 2.4G receiver: a request, and at most two more for what got lost.
struct ReceiverRead {
    enum Timing {
        /// How long to wait for the first packet, and the silence after which a burst has ended.
        static let first: TimeInterval = 1.5
        static let silence: TimeInterval = 0.35
        /// Longer than any burst. Whatever is still talking then is not asked again.
        static let total: TimeInterval = 3
        /// From one request to the next.
        static let apart: TimeInterval = 0.5
        static let requests = 3
    }

    /// Why there is no block.
    enum Gap: String, Codable, Sendable {
        case nothing = "no_reply"
        case incomplete
        case contradicted
        case error = "error_bit"
        case trailer = "bad_trailer"
        case keysInUse = "keys_in_use"
    }

    private(set) var attempts: [[Int]] = []
    private(set) var result: Result<ReceiverBlock, Missing> = .failure(Missing(gap: .nothing))
    /// What came, for showing single settings.
    private(set) var partial = PartialWirelessConfig()

    struct Missing: Error, Equatable { let gap: Gap }

    var block: ReceiverBlock? { try? result.get() }
    var gap: Gap? { if case .failure(let missing) = result { missing.gap } else { nil } }

    /// `next` hands over the next frame, or nil when none came in time. `connection` remembers the block
    /// if the read came whole, and otherwise forgets the one before.
    static func take(
        from channel: WirelessChannel, over connection: ReceiverConnection, rest: WirelessRest, next: (TimeInterval) -> [UInt8]?, log: (WirelessLogEntry) -> Void
    ) -> ReceiverRead {
        var read = ReceiverRead()
        defer { connection.hasRead(read.block) }
        guard rest.isQuiet() else {
            log(.postponed(.config))
            read.result = .failure(Missing(gap: .keysInUse))
            return read
        }
        var assembly = ReceiverAssembly(startedAt: rest.now())
        for request in 1...Timing.requests {
            let sentAt = rest.now()
            log(.requested(.config, status: channel.send(.config)))
            var firstAt: TimeInterval?
            var end = sentAt + Timing.first
            while let frame = next(end - rest.now()) {
                guard assembly.add(frame, at: rest.now()) else { continue }
                _ = read.partial.add(frame)
                firstAt = firstAt ?? rest.now()
                end = min(rest.now() + Timing.silence, sentAt + Timing.total)
            }
            log(.configAttempt(request, packets: assembly.attempts[request - 1], first: firstAt.map { $0 - sentAt }, total: rest.now() - sentAt))
            let hasEnded = rest.now() < sentAt + Timing.total
            // A keyboard that says nothing at all is not asked again; it is asleep or somewhere else.
            guard request < Timing.requests, firstAt != nil, hasEnded, !assembly.isWhole, !assembly.isSpoiled else { break }
            while next(sentAt + Timing.apart - rest.now()) != nil {}
            guard rest.isQuiet() else {
                log(.postponed(.config))
                break
            }
            assembly.beginAnotherAttempt()
        }
        read.attempts = assembly.attempts
        if let block = assembly.block {
            read.result = .success(block)
            log(.block(block))
        } else {
            let gap: Gap = assembly.hasError ? .error : assembly.isContradicted ? .contradicted
                : assembly.isEmpty ? .nothing : assembly.isWhole ? .trailer : .incomplete
            read.result = .failure(Missing(gap: gap))
        }
        return read
    }
}
