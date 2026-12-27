import Foundation
import Hi75Core

/// The one path by which anything is written to the keyboard over Bluetooth, and the only code that
/// sends a `BluetoothPacket`: read once more → compare → journal → ten packets → read.
///
/// SAFETY: stricter than `ReceiverWriter`, as nobody has measured such a write. A packet goes out once,
/// and only when every one before it came back as it was sent. Anything else ends the sending for good:
/// no packet again, no second attempt, and nothing is put back from here.
final class BluetoothWriter {
    enum Timing {
        static let packetPause: TimeInterval = 0.020
        static let echo: TimeInterval = 1
        /// Reads right before the first packet, all of them, so that more than packets 0 and 1 are compared.
        static let freshReads = 5
        /// From the last packet to the first read after it.
        static let settle: TimeInterval = 0.6
        static let reads = 10
        /// How long to wait for the keys to come to rest, before a read and in the middle of a write.
        static let rest: TimeInterval = 5
        static let look: TimeInterval = 0.05
        // For a change of the lighting:
        /// The same reads, before the first write over a connection and before the later ones. More are
        /// made, up to `freshMost`, only as long as packets 0 and 1 have not both come.
        static let freshFirst = 3
        static let freshLater = 1
        static let freshMost = 3
        /// So long the last read after a write may stand in for the read before the next one.
        static let freshFor: TimeInterval = 10
        /// Reads after the write at most, if it changed no packet but these, which nearly always come.
        static let common: Set<Int> = [0, 1, 5]
        static let readsOfCommon = 3
        static let readsOfOthers = 6
        /// So long the reads after the write wait for the keys, all together. People go straight back to
        /// typing, and the reads before the next write look as well.
        static let restForReads: TimeInterval = 5
    }

    private let channel: BluetoothWriteChannel
    private let rest: WirelessRest
    /// When a key was last pressed or let go, by the clock of `rest`.
    private let lastKeyAt: () -> TimeInterval
    private let journal: ReceiverJournal
    private let date: () -> Date
    private let log: (WirelessLogEntry) -> Void
    private var events: [BluetoothRun.Event] = []
    private var isStoredSeen = false
    /// A packet that went out got no answer of any kind.
    private var isUnanswered = false
    /// The packets that went out, and when the last did.
    private var sent: [Int] = []
    private var lastSentAt: TimeInterval = -.infinity
    /// No request goes out before this.
    private var nextRequestAt: TimeInterval

    init(
        channel: BluetoothWriteChannel, rest: WirelessRest, lastKeyAt: @escaping () -> TimeInterval, notBefore: TimeInterval,
        journal: ReceiverJournal, date: @escaping () -> Date, log: @escaping (WirelessLogEntry) -> Void
    ) {
        self.channel = channel
        self.rest = rest
        self.lastKeyAt = lastKeyAt
        nextRequestAt = notBefore
        self.journal = journal
        self.date = date
        self.log = log
    }

    /// Runs one of the two experiments. `willSend` is called right before the first packet, and nothing
    /// goes out if it throws. Throws if nothing went out.
    func run(_ experiment: BluetoothExperiment, _ target: BluetoothTarget, willSend: () throws -> Void) throws -> BluetoothRun {
        let block = target.block
        guard let gathered = block.gathered, channel.connectionID == gathered.connectionID else { throw BluetoothRefusal.reconnected }
        let end = try write(
            BluetoothOrder(experiment), target, fresh: freshReads(Timing.freshReads, atMost: Timing.freshReads), untouchedSince: gathered.at,
            willSend: willSend, readsAtMost: Timing.reads, waitsAtMost: nil, isEnough: { _ in false }
        ) { experiment.verdict(before: block.bytes, intended: target.bytes, sent: $0, isEchoed: $1, reads: $2) }
        return BluetoothRun(
            experiment: experiment, time: date().ISO8601Format(), block: ReceiverBlock.hex(target.bytes),
            intended: target.intended,
            carried: block.origins.indices.filter { block.origins[$0] == .carried },
            packets: end.packets.map { .init(index: $0.index, isEchoed: $0.echoed, isRefused: $0.refused, sendStatus: $0.sendStatus ?? 0, echoMs: $0.echoMs) },
            reads: end.reads, events: events, isStoredSeen: isStoredSeen, verdict: end.verdict, check: nil)
    }

    /// Changes the lighting. `served`: the last read after the write before this one, if it may stand in
    /// for a fresh one. `isFirst`: nothing was written over this connection yet. Also gives the last read.
    func change(
        _ target: BluetoothTarget, served: WirelessReading.BluetoothConfig?, isFirst: Bool, willSend: () throws -> Void
    ) throws -> (run: BluetoothLightingRun, last: WirelessReading.BluetoothConfig?) {
        let fresh = try served.map { [$0] } ?? freshReads(isFirst ? Timing.freshFirst : Timing.freshLater, atMost: Timing.freshMost)
        guard let first = fresh.first else { throw BluetoothRefusal.notAnswering }
        let (before, intended) = (target.block.bytes, target.bytes)
        let isCommon = BluetoothLightingOutcome.touched(from: before, to: intended).isSubset(of: Timing.common)
        let end = try write(
            .lighting, target, fresh: fresh, untouchedSince: first.sentAt, willSend: willSend,
            readsAtMost: isCommon ? Timing.readsOfCommon : Timing.readsOfOthers, waitsAtMost: Timing.restForReads,
            isEnough: { BluetoothLightingOutcome.isSettled(before: before, intended: intended, reads: $0) }
        ) { BluetoothLightingOutcome.of(before: before, intended: intended, sent: $0, isEchoed: $1, isUnanswered: isUnanswered, reads: $2) }
        return (BluetoothLightingRun(time: date().ISO8601Format(), intended: target.intended, outcome: end.verdict), end.last)
    }

    private struct End<Verdict> {
        let packets: [PacketReport]
        let reads: [BluetoothRun.Read]
        let last: WirelessReading.BluetoothConfig?
        let verdict: Verdict
    }

    /// The one way from a target to the keyboard and back. `since`: no key may have been used after that.
    /// `waitsAtMost`: how long the reads may wait for the keys, all together; nil: each waits on its own.
    private func write<Verdict: BluetoothEnding>(
        _ order: BluetoothOrder, _ target: BluetoothTarget, fresh: [WirelessReading.BluetoothConfig], untouchedSince since: TimeInterval,
        willSend: () throws -> Void, readsAtMost: Int, waitsAtMost: TimeInterval?, isEnough: ([[BluetoothRun.Read.Packet]]) -> Bool,
        verdict: (_ sent: [Int], _ isEchoed: Bool, _ reads: [[BluetoothRun.Read.Packet]]) -> Verdict
    ) throws -> End<Verdict> {
        pass(until: nextRequestAt)
        let ready = try BluetoothReadyTarget(target, for: order, fresh: fresh)
        guard lastKeyAt() < since else { throw BluetoothRefusal.keysInUse }
        let entry: ReceiverJournal.BluetoothEntry
        do { entry = try journal.start(order, before: target.block, intended: target) } catch { throw BluetoothRefusal.noJournal }
        log(.bluetoothWriteStarted(order))
        do { try willSend() } catch {
            finish(entry, [], [], nil)
            throw error
        }

        events = []
        var reports: [PacketReport] = []
        for index in order.terms.packets {
            guard sent == Array(0..<index), reports.allSatisfy(\.echoed) else { break }
            guard let report = deliver(ready.packet(index), untouchedSince: since) else { break }
            reports.append(report)
        }
        guard !sent.isEmpty else {
            finish(entry, [], [], nil)
            throw BluetoothRefusal.keysInUse
        }

        pass(until: lastSentAt + Timing.settle)
        var patience = waitsAtMost ?? Timing.rest
        var reads: [BluetoothRun.Read] = []
        var last: WirelessReading.BluetoothConfig?
        for number in 1...readsAtMost where !isEnough(reads.map(\.packets)) {
            log(.bluetoothRead(order, number: number))
            if waitsAtMost == nil { patience = Timing.rest }
            guard let read = read(waitingUpTo: &patience) else { continue }
            last = read
            reads.append(.init(
                afterMs: Self.ms(read.sentAt - lastSentAt),
                packets: read.packets.map { .init(index: $0.packet.index, payload: ReceiverBlock.hex($0.packet.payload)) }))
        }
        let verdict = verdict(sent, reports.allSatisfy(\.echoed), reads.map(\.packets))
        finish(entry, reports, reads, verdict.end)
        return End(packets: reports, reads: reads, last: last, verdict: verdict)
    }

    // MARK: Steps

    /// Several reads in a row: `count`, and more only while packets 0 and 1 have not both come.
    private func freshReads(_ count: Int, atMost most: Int) throws(BluetoothRefusal) -> [WirelessReading.BluetoothConfig] {
        var reads: [WirelessReading.BluetoothConfig] = []
        while reads.count < count || (reads.count < most && !BluetoothReadyTarget.hasAll(reads)) {
            var patience = Timing.rest
            guard let read = read(waitingUpTo: &patience) else { throw .keysInUse }
            reads.append(read)
        }
        return reads
    }

    /// Sends one packet, once. Nil if a key was held all the while, or was used before the first packet;
    /// then it did not go out.
    private func deliver(_ packet: BluetoothPacket, untouchedSince since: TimeInterval) -> PacketReport? {
        pass(until: rest.now() + Timing.packetPause)
        guard wait(until: { !rest.isAnyKeyDown() }), !sent.isEmpty || lastKeyAt() < since else { return nil }
        let sentAt = rest.now()
        lastSentAt = sentAt
        sent.append(packet.index)
        var report = PacketReport(index: packet.index, sends: 1)
        let status = channel.send(packet)
        report.sendStatus = status
        log(.bluetoothPacketSent(packet, status: status))
        var answer: ReceiverPacket.Answer?
        while answer == nil, let frame = next(within: sentAt + Timing.echo - rest.now()) { answer = packet.answer(in: frame) }
        let latency = rest.now() - sentAt
        switch answer {
        case .echo:
            report.echoed = true
            report.echoMs = Self.ms(latency)
        case .refusal(let reply):
            report.refused = true
            report.otherReplies = [reply]
        case .different(let reply): report.otherReplies = [reply]
        case nil: isUnanswered = true
        }
        log(.bluetoothPacketAnswered(packet, answer, latency: latency))
        return report
    }

    /// Nil if the keys did not come to rest in time; then no request went out. What it waited is taken
    /// off `patience`.
    private func read(waitingUpTo patience: inout TimeInterval) -> WirelessReading.BluetoothConfig? {
        pass(until: nextRequestAt)
        let start = rest.now()
        let isQuiet = wait(by: start + patience, until: rest.isQuiet)
        patience -= rest.now() - start
        guard isQuiet else { return nil }
        let read = WirelessReading.takeBluetoothConfig(from: channel, rest: rest, next: next, log: log)
        nextRequestAt = rest.now() + BluetoothCensus.Timing.apart
        return read
    }

    private func finish(_ entry: ReceiverJournal.BluetoothEntry, _ packets: [PacketReport], _ reads: [BluetoothRun.Read], _ verdict: BluetoothEnd?) {
        try? journal.end(entry, packets: packets, reads: reads, events: events, verdict: verdict)
        log(.bluetoothWriteEnded(entry.kind, verdict))
    }

    private static func ms(_ seconds: TimeInterval) -> Int { Int((seconds * 1000).rounded()) }

    // MARK: Time. It passes only while listening, so that nothing the keyboard says is missed.

    private func next(within seconds: TimeInterval) -> [UInt8]? {
        let frame = channel.nextReport(within: seconds)
        if let event = frame.flatMap(WirelessEvent.init) {
            log(.event(event))
            if !sent.isEmpty { events.append(.init(text: event.text, afterMs: Self.ms(rest.now() - lastSentAt))) }
            if event.type == WirelessEvent.stored, sent.last == PartialWirelessConfig.packetCount - 1 { isStoredSeen = true }
        }
        return frame
    }

    private func pass(until time: TimeInterval) { while next(within: time - rest.now()) != nil {} }

    private func wait(by end: TimeInterval? = nil, until isRight: () -> Bool) -> Bool {
        let end = end ?? rest.now() + Timing.rest
        while !isRight() {
            guard rest.now() < end else { return false }
            pass(until: rest.now() + Timing.look)
        }
        return true
    }
}
