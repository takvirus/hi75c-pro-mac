import Foundation
import Hi75Core

/// The one path by which anything is written to the keyboard through the 2.4G receiver, as
/// `ConfigWriter` is over the cable: read twice → compute → guard → journal → write → read back →
/// once more → put back. The only one that sends a packet.
///
/// It exists for as long as the receiver is open, and needs a `ReceiverChannel` to be made.
final class ReceiverWriter {
    enum Timing {
        static let packetPause: TimeInterval = 0.020
        static let echo: TimeInterval = 1
        /// Of one packet, but for the last: see `deliver`.
        static let sends = 3
        /// From the last packet to the read that checks it; the firmware stores after about 0.6 s.
        static let settle: TimeInterval = 0.6
        /// The last look of the lab, from the last packet.
        static let late: TimeInterval = 2.5
        static let reads = 3
        static let writes = 2
        /// How long to wait for the keys to come to rest, before a read and in the middle of a write.
        static let rest: TimeInterval = 5
        static let look: TimeInterval = 0.05
    }

    /// The lighting is as wished, or it is not and `state` says how things are.
    struct Outcome: Equatable {
        let state: ReceiverVerdict
        /// The last whole read, if it shows what the keyboard holds now.
        let block: ReceiverBlock?
        /// Nothing was sent: the keyboard already had these values.
        var isUntouched = false
    }

    private let channel: ReceiverChannel
    private let connection: ReceiverConnection
    private let rest: WirelessRest
    private let editing: ReceiverEditing
    private let journal: ReceiverJournal
    private let date: () -> Date
    private let log: (WirelessLogEntry) -> Void
    /// What the keyboard sent unasked since the write began, and how long after the packet before it.
    private var events: [(event: WirelessEvent, sinceLastPacket: TimeInterval?)] = []
    /// When a packet last went out.
    private var lastSentAt: TimeInterval = -.infinity
    /// No request goes out before this.
    private var nextRequestAt: TimeInterval

    init(
        channel: ReceiverChannel, connection: ReceiverConnection, rest: WirelessRest, notBefore: TimeInterval, editing: ReceiverEditing,
        journal: ReceiverJournal, date: @escaping () -> Date, log: @escaping (WirelessLogEntry) -> Void
    ) {
        self.channel = channel
        self.connection = connection
        self.rest = rest
        nextRequestAt = notBefore
        self.editing = editing
        self.journal = journal
        self.date = date
        self.log = log
    }

    // MARK: The lighting

    func writeLighting(_ change: ReceiverEditing.Lighting) throws -> Outcome {
        let baseline = try takeBaseline()
        let target = try ReceiverTarget(baseline) { try editing.lighting(change, on: $0) }
        let before = baseline.block.bytes
        guard target.bytes != before else { return Outcome(state: .written, block: baseline.block, isUntouched: true) }

        let entry = try note(.fullWrite, before: before, intended: target.bytes)
        let (attempts, last) = writeUntilRight(target)
        let isRight = last?.bytes == target.bytes
        finish(entry, .fullWrite, attempts: attempts, verdict: isRight ? .written : .notVerified)
        if isRight { return Outcome(state: .written, block: last) }
        // A key was held all the while, and not one packet went out: there is nothing to put back.
        guard attempts.contains(where: { $0.packets.contains { $0.sends > 0 } }) else { return Outcome(state: .unchanged, block: baseline.block) }

        let undo = putBack(baseline)
        if let now = undo.block?.bytes, now == target.bytes { return Outcome(state: .written, block: undo.block) }
        let neverChanged = attempts.allSatisfy { $0.readBacks.last?.block?.bytes == before }
        return undo.state == .undone && neverChanged ? Outcome(state: .unchanged, block: undo.block) : undo
    }

    // MARK: A packet left out

    /// Runs one experiment of the table. `willLock` is called after an unexpected outcome, before
    /// anything else is sent, and when the old block could not be put back. A packet goes out once and
    /// not again: whether it arrived is not known, and a second copy could be taken for the next one.
    func run(
        _ experiment: LabExperiment, by permit: LabPermit, restart: LabRun.Restart?, willSend: (ReceiverTarget) throws -> Void, willLock: () -> Void
    ) throws -> (LabRun, ReceiverBlock?) {
        let plan = experiment.plan
        let baseline = try takeBaseline()
        let targets = try experiment.targets(from: baseline, editing)
        let before = baseline.block.bytes
        try willSend(targets.write)
        let entry = try note(plan.kind, before: before, intended: targets.write.bytes, lone: targets.lone?.bytes)

        var steps: [Attempt] = []
        var packets: [LabRun.Packet] = []
        var reads: [(read: LabRun.Read, block: ReceiverBlock?)] = []
        /// False, and nothing more goes out, as soon as one packet does not come back.
        func send(_ target: ReceiverTarget, _ indexes: [Int], isLone: Bool) -> Bool {
            var reports: [PacketReport] = []
            for index in indexes {
                let report = deliver(target.packet(index), sends: 1)
                reports.append(report)
                guard report.sends > 0 else { break }
                packets.append(.init(index: index, isLone: isLone, isEchoed: report.echoed, isRefused: report.refused, echoMs: report.echoMs))
                if !report.echoed { break }
            }
            steps.append((reports, []))
            return reports.count == indexes.count && reports.allSatisfy(\.echoed)
        }
        func look(after seconds: TimeInterval, tries: Int) {
            pass(until: lastSentAt + seconds)
            let number = reads.count + 1
            let afterMs = Self.ms(rest.now() - lastSentAt)
            log(.labRead(experiment, number: number))
            let readBack = readBack(tries: tries, name: "R\(number)")
            steps[steps.count - 1].readBacks.append(readBack)
            let changes = readBack.block.map { ReceiverBlock.changes(from: before, to: $0.bytes) }
            reads.append((.init(name: "R\(number)", afterMs: afterMs, changes: changes, gap: readBack.gap?.rawValue), readBack.block))
        }

        var isGoing = true
        if let index = plan.lone, let lone = targets.lone {
            isGoing = send(lone, [index], isLone: true)
            if !packets.isEmpty { look(after: Timing.settle, tries: Timing.reads) }
            isGoing = isGoing && reads.last?.block?.bytes == before
        }
        if isGoing {
            let sentBefore = packets.count
            isGoing = send(targets.write, plan.write, isLone: false)
            // A key can keep it from starting, and then there is nothing new to look at.
            if packets.count > sentBefore {
                look(after: Timing.settle, tries: 1)
                look(after: Timing.late, tries: Timing.reads)
            }
        }
        guard !packets.isEmpty else {
            steps[0].readBacks = [ReadBack(block: nil, gap: .keysInUse)]
            finish(entry, plan.kind, attempts: steps, verdict: .unchanged)
            throw ReceiverRefusal.keysInUse
        }
        let verdict = experiment.verdict(before: before, targets: targets, reads: reads.map(\.block?.bytes), isEchoed: isGoing)
        let seen = events.map { LabRun.Event(text: $0.event.text, afterMs: Self.ms($0.sinceLastPacket ?? 0)) }
        finish(entry, plan.kind, attempts: steps, verdict: verdict)

        var run = LabRun(
            experiment: experiment, time: date().ISO8601Format(), intended: ReceiverBlock.changes(from: before, to: targets.write.bytes),
            lone: targets.lone.map { ReceiverBlock.changes(from: before, to: $0.bytes) }, packets: packets, reads: reads.map(\.read), events: seen,
            verdict: verdict, undo: nil, restart: restart)
        // What was last sent is a sound lighting, but one nobody asked for: put back, too, and no reason to lock.
        guard verdict == .unexpected || verdict == .fromLastSent else { return (run, reads.last?.block) }
        if verdict == .unexpected { willLock() }
        let undo = putBack(baseline)
        if undo.state != .undone { willLock() }
        run.undo = undo.state
        return (run, undo.block)
    }

    // MARK: Steps

    /// Two whole reads with the same result, or an error that says why there is no such thing.
    ///
    /// The first may be the newest one over this connection, whoever took it: then one read is enough.
    /// If it is not half a second old yet, the second waits for that. If the two differ, somebody
    /// changed the settings on the keyboard meanwhile, and the second takes the place of the first.
    private func takeBaseline() throws -> ReceiverBaseline {
        for _ in 0..<(connection.newest == nil ? 1 : 2) {
            guard waitForRest() else { throw ReceiverRefusal.keysInUse }
            let first = try connection.newest ?? whole(read())
            pass(until: first.endedAt + ReceiverBaseline.apart)
            guard waitForRest() else { throw ReceiverRefusal.keysInUse }
            let second = try whole(read())
            if let baseline = ReceiverBaseline(first, second) { return baseline }
        }
        throw ReceiverRefusal.unsteady
    }

    private func whole(_ read: ReceiverRead) throws -> ReceiverBlock {
        if let block = read.block { return block }
        switch read.gap {
        case .nothing: throw ReceiverRefusal.notAnswering
        case .keysInUse: throw ReceiverRefusal.keysInUse
        case .incomplete, .contradicted, .error, .trailer, nil: throw ReceiverRefusal.incomplete
        }
    }

    private typealias Attempt = (packets: [PacketReport], readBacks: [ReadBack])

    /// Writes the block and reads it back, and does both once more if it is not there.
    private func writeUntilRight(_ target: ReceiverTarget) -> (attempts: [Attempt], last: ReceiverBlock?) {
        var attempts: [Attempt] = []
        repeat {
            var packets: [PacketReport] = []
            for index in 0..<ReceiverTarget.packetCount {
                let report = deliver(target.packet(index), sends: Timing.sends)
                packets.append(report)
                if !report.echoed { break }
            }
            pass(until: rest.now() + Timing.settle)
            attempts.append((packets, [readBack(tries: Timing.reads)]))
        } while attempts.count < Timing.writes && attempts.last?.readBacks.last?.block?.bytes != target.bytes
        return (attempts, attempts.last?.readBacks.last?.block)
    }

    /// Never throws, and does not stop for a journal that cannot be written: by now something was sent.
    private func putBack(_ baseline: ReceiverBaseline) -> Outcome {
        let before = baseline.block.bytes
        let entry = try? note(.undo, before: before, intended: before)
        let (attempts, last) = writeUntilRight(ReceiverTarget(baseline))
        let state: ReceiverVerdict = last?.bytes == before ? .undone : .unknown
        if let entry { finish(entry, .undo, attempts: attempts, verdict: state) } else { log(.writeEnded(.undo, state)) }
        return Outcome(state: state, block: last)
    }

    /// Sends one packet until the keyboard sends it back, `sends` times at most.
    ///
    /// The last one goes out once, whatever `sends` says: the keyboard applies its buffer when that
    /// packet comes, and a second one alone would apply whatever the buffer holds by then. Without its
    /// echo the block is read back, and if it is not right, all ten are sent again.
    private func deliver(_ packet: ReceiverPacket, sends: Int) -> PacketReport {
        let most = packet.index == ReceiverTarget.packetCount - 1 ? 1 : sends
        var report = PacketReport(index: packet.index)
        while report.sends < most, !report.echoed {
            pass(until: rest.now() + Timing.packetPause)
            guard waitForNoKeyDown() else { break }
            connection.willWrite()
            let sentAt = rest.now()
            lastSentAt = sentAt
            report.sends += 1
            log(.packetSent(packet, send: report.sends, status: channel.send(packet)))
            var answer: ReceiverPacket.Answer?
            while answer == nil, let frame = next(within: sentAt + Timing.echo - rest.now()) { answer = packet.answer(in: frame) }
            switch answer {
            case .echo:
                report.echoed = true
                report.echoMs = Self.ms(rest.now() - sentAt)
            case .refusal(let reply):
                report.refused = true
                report.otherReplies.append(reply)
            case .different(let reply): report.otherReplies.append(reply)
            case nil: break
            }
            log(.packetAnswered(packet, answer, latency: rest.now() - sentAt))
        }
        return report
    }

    private static func ms(_ seconds: TimeInterval) -> Int { Int((seconds * 1000).rounded()) }

    /// `name`: what the lab calls this read.
    private func readBack(tries: Int, name: String? = nil) -> ReadBack {
        var gap: ReceiverRead.Gap?
        for _ in 0..<tries {
            guard waitForRest() else {
                gap = .keysInUse
                continue
            }
            let read = read()
            if let block = read.block { return ReadBack(block: block, gap: nil, name: name) }
            gap = read.gap
        }
        return ReadBack(block: nil, gap: gap, name: name)
    }

    private func read() -> ReceiverRead {
        pass(until: nextRequestAt)
        let read = ReceiverRead.take(from: channel, over: connection, rest: rest, next: next, log: log)
        nextRequestAt = rest.now() + ReceiverRead.Timing.apart
        return read
    }

    private func note(_ kind: ReceiverWriteKind, before: [UInt8], intended: [UInt8], lone: [UInt8]? = nil) throws -> ReceiverJournal.Entry {
        events = []
        do {
            let entry = try journal.start(kind, before: before, intended: intended, lone: lone)
            log(.writeStarted(kind))
            return entry
        } catch { throw ReceiverRefusal.noJournal }
    }

    private func finish(_ entry: ReceiverJournal.Entry, _ kind: ReceiverWriteKind, attempts: [Attempt], verdict: ReceiverVerdict) {
        try? journal.end(
            entry, attempts: attempts.map { .init(packets: $0.packets, readBacks: $0.readBacks.map(ReceiverJournal.Look.init)) },
            events: events.map(\.event), verdict: verdict)
        log(.writeEnded(kind, verdict))
    }

    // MARK: Time. It passes only while listening, so that nothing the keyboard says is missed.

    private func next(within seconds: TimeInterval) -> [UInt8]? {
        let frame = channel.nextReport(within: seconds)
        if let event = frame.flatMap(WirelessEvent.init) {
            events.append((event, lastSentAt.isFinite ? rest.now() - lastSentAt : nil))
            log(.event(event))
        }
        return frame
    }

    private func pass(until time: TimeInterval) { while next(within: time - rest.now()) != nil {} }

    private func waitForRest() -> Bool { wait { rest.isQuiet() } }

    /// Enough in the middle of a write, which should not take long: what matters is that no key is
    /// held while a frame goes out.
    private func waitForNoKeyDown() -> Bool { wait { !rest.isAnyKeyDown() } }

    private func wait(until isRight: () -> Bool) -> Bool {
        let end = rest.now() + Timing.rest
        while !isRight() {
            guard rest.now() < end else { return false }
            pass(until: rest.now() + Timing.look)
        }
        return true
    }
}
