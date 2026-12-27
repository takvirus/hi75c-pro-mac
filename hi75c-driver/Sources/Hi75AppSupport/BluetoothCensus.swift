import Foundation
import Hi75Core

/// Many reads of the config over Bluetooth in a row, to count which packets arrive: macOS never gets all
/// ten of one reply. Does each come often enough, and always the same, for a whole block to be gathered?
///
/// SAFETY: it only reads, and with the request the app always sends over Bluetooth. What it gathers is
/// counted and compared here. `BluetoothDesk` is given the reads, too, and may make a block of them for
/// the two experiments over Bluetooth; a `ReceiverBlock` comes out of `ReceiverAssembly` alone.
/// `SafetyTests` pins both.
enum BluetoothCensus {
    enum Timing {
        static let reads = 40
        /// From the end of one read to the next request, and at most so much more by chance, so that the
        /// reads do not keep step with the radio.
        static let apart: TimeInterval = 0.6
        static let jitter: TimeInterval = 0.3
        /// For all of it, waiting for the keys included.
        static let total: TimeInterval = 90
        /// After so many reads in a row without a reply the keyboard is asleep or somewhere else.
        static let silentReads = 3
        /// How often to look at the keys, the connection and the Stop button while waiting.
        static let look: TimeInterval = 0.25
    }

    /// `chance` gives 0 to 1. `reasonToStop` is asked before every request and while waiting; `hasRead`
    /// is told how many reads are done, and what the last one brought.
    static func take(
        from channel: WirelessChannel, rest: WirelessRest, notBefore: TimeInterval, chance: () -> Double,
        reasonToStop: () -> CensusReport.End?, hasRead: (Int, WirelessReading.BluetoothConfig) -> Void, log: (WirelessLogEntry) -> Void
    ) -> (reads: [[CensusReport.Sighting]], end: CensusReport.End) {
        var reads: [[CensusReport.Sighting]] = []
        let deadline = rest.now() + Timing.total
        func next(within seconds: TimeInterval) -> [UInt8]? {
            let frame = channel.nextReport(within: seconds)
            if let event = frame.flatMap(WirelessEvent.init) { log(.event(event)) }
            return frame
        }
        var nextAt = notBefore
        while reads.count < Timing.reads {
            while true {
                if let reason = reasonToStop() { return (reads, reason) }
                guard rest.now() < deadline else { return (reads, .timeout) }
                if rest.now() >= nextAt, rest.isQuiet() { break }
                let until = nextAt > rest.now() ? min(nextAt, rest.now() + Timing.look) : rest.now() + Timing.look
                while next(within: until - rest.now()) != nil {}
            }
            // Nil: a key came this very moment.
            guard let read = WirelessReading.takeBluetoothConfig(from: channel, rest: rest, next: next, log: log) else { continue }
            reads.append(read.packets.map { .init(index: $0.packet.index, ms: Int((($0.at - read.sentAt) * 1000).rounded()), payload: $0.packet.payload) })
            log(.censusRead(reads.count, .init(reads[reads.count - 1])))
            hasRead(reads.count, read)
            nextAt = rest.now() + Timing.apart + Timing.jitter * min(max(chance(), 0), 1)
            let latest = reads.suffix(Timing.silentReads)
            if latest.count == Timing.silentReads, latest.allSatisfy(\.isEmpty) { return (reads, .silence) }
        }
        return (reads, .finished)
    }
}

/// What a census showed. Kept in `bluetooth-census.json`, the newest only, and shown by the page.
public struct CensusReport: Codable, Equatable, Sendable {
    /// Why it ended. The page has a text for each.
    public enum End: String, Codable, CaseIterable, Sendable {
        case finished, stopped, timeout, silence
        case notOnBluetooth = "not_on_bluetooth"
        case noAccess = "no_access"
        case notOpened = "not_opened"
    }

    /// One packet of a reply that passed every check.
    struct Sighting: Equatable {
        let index: Int
        /// Since the request.
        let ms: Int
        let payload: [UInt8]
    }

    public struct Read: Codable, Equatable, Sendable {
        public struct Packet: Codable, Equatable, Sendable {
            public let index: Int
            public let ms: Int
        }

        /// In the order they came.
        public let packets: [Packet]

        init(_ sightings: [Sighting]) { packets = sightings.map { .init(index: $0.index, ms: $0.ms) } }

        var indexes: [Int] { Set(packets.map(\.index)).sorted() }
        var text: String { packets.isEmpty ? "no packets" : "packets " + packets.map { "\($0.index) after \($0.ms) ms" }.joined(separator: ", ") }
    }

    public struct Index: Codable, Equatable, Sendable {
        public let index: Int
        /// The reads it came in.
        public let seen: Int
        /// The different contents it had, in the order they first came. More than one is not steady.
        public let payloads: [String]
        public let isSteady: Bool
    }

    /// The reads that brought just these packets.
    public struct Group: Codable, Equatable, Sendable {
        public let packets: [Int]
        public let count: Int
    }

    /// Against the newest whole block that was read over the 2.4G receiver.
    public struct Comparison: Codable, Equatable, Sendable {
        public let readAt: String
        /// How old that block was when the census ended.
        public let ageSeconds: Int
        /// The packets that could be compared: those that were seen and steady.
        public let packets: [Int]
        /// `before` is the receiver's byte, `after` the one over Bluetooth.
        public let changes: [ByteChange]
    }

    /// So often every packet has to have come, and with the same bytes, for a block to count as gathered.
    static let enough = 2

    public let time: String
    public let wanted: Int
    public let end: End
    public let reads: [Read]
    /// All ten, seen or not.
    public let indexes: [Index]
    /// The most frequent first.
    public let groups: [Group]
    /// Every packet came often enough and was steady, and the end mark is right.
    public let isWhole: Bool
    /// Nil if no block was ever read over the receiver.
    @Nullable public var receiver: Comparison?

    init(_ sightings: [[Sighting]], end: End, at date: Date, receiver known: CensusStore.KnownBlock?) {
        time = date.ISO8601Format()
        wanted = BluetoothCensus.Timing.reads
        self.end = end
        reads = sightings.map(Read.init)
        var payloads: [Int: [[UInt8]]] = [:]
        for sighting in sightings.joined() where !payloads[sighting.index, default: []].contains(sighting.payload) {
            payloads[sighting.index, default: []].append(sighting.payload)
        }
        let sets = reads.map(\.indexes)
        indexes = (0..<PartialWirelessConfig.packetCount).map { index in
            let found = payloads[index] ?? []
            return Index(index: index, seen: sets.count { $0.contains(index) }, payloads: found.map(ReceiverBlock.hex), isSteady: found.count == 1)
        }
        groups = Dictionary(grouping: sets) { $0 }.map { Group(packets: $0.key, count: $0.value.count) }
            .sorted { ($1.count, $0.packets.map(String.init).joined()) < ($0.count, $1.packets.map(String.init).joined()) }
        isWhole = indexes.allSatisfy { $0.seen >= Self.enough && $0.isSteady }
            && payloads[PartialWirelessConfig.packetCount - 1]?.first == ReceiverBlock.trailer
        _receiver = Nullable(wrappedValue: known.map { known in
            let steady = payloads.filter { $0.value.count == 1 }.sorted { $0.key < $1.key }
            return Comparison(
                readAt: known.readAt.ISO8601Format(), ageSeconds: max(0, Int(date.timeIntervalSince(known.readAt))), packets: steady.map(\.key),
                changes: steady.flatMap { index, found in
                    let range = ReceiverTarget.range(ofPacket: index)
                    return ReceiverBlock.changes(from: Array(known.bytes[range]), to: found[0]).map {
                        ByteChange(offset: range.lowerBound + $0.offset, before: $0.before, after: $0.after)
                    }
                })
        })
    }

    var text: String {
        let counts = indexes.map { "\($0.index):\($0.seen)" + ($0.payloads.count > 1 ? " unsteady" : "") }.joined(separator: ", ")
        let sets = groups.map { "{" + $0.packets.map(String.init).joined(separator: " ") + "} x\($0.count)" }.joined(separator: ", ")
        let difference = receiver.map {
            "against the receiver block of \($0.readAt), packets \($0.packets.map(String.init).joined(separator: " ")): "
                + ($0.changes.isEmpty ? "no byte differs" : "offsets \($0.changes.map { String($0.offset) }.joined(separator: " ")) differ")
        }
        return "\(end.rawValue), \(reads.count) of \(wanted) reads; seen \(counts); sets \(sets.isEmpty ? "none" : sets); "
            + "\(isWhole ? "a whole block" : "no whole block"); \(difference ?? "no receiver block to compare with")"
    }
}

/// What the page gets about the census.
public struct CensusStateReply: Codable, Equatable, Sendable {
    public struct Progress: Codable, Equatable, Sendable {
        public let done: Int
        public let wanted: Int
    }

    /// May be started now.
    public let isEnabled: Bool
    /// Nil when none is running.
    @Nullable public var running: Progress?
    @Nullable public var last: CensusReport?

    static let off = CensusStateReply(isEnabled: false, running: nil, last: nil)
}

/// Why no census was started.
enum CensusRefusal: Error, CaseIterable {
    case notOnBluetooth, noAccess, isRunning

    var failure: BridgeFailure {
        switch self {
        case .notOnBluetooth: return BridgeFailure(code: "census_not_on_bluetooth", message: AppStrings.censusNotOnBluetooth)
        case .noAccess: return BridgeFailure(code: "census_no_access", message: AppStrings.censusNoAccess)
        case .isRunning: return BridgeFailure(code: "census_running", message: AppStrings.censusIsRunning)
        }
    }
}

/// Two small files in the support folder: the newest census, and the newest whole block that came over
/// the receiver, for the census to be compared with.
///
/// SAFETY: neither is a backup. The block that is read back from here is `KnownBlock`, which nothing
/// that writes takes.
final class CensusStore: @unchecked Sendable {
    static let reportFile = "bluetooth-census.json"
    static let blockFile = "receiver-block.json"

    struct KnownBlock: Equatable {
        let bytes: [UInt8]
        let readAt: Date
    }

    private struct BlockFile: Codable {
        let readAt: String
        let block: String
    }

    private let directory: URL
    private let lock = NSLock()
    /// Touched only under `lock`.
    private var report: CensusReport?

    init(directory: URL) {
        self.directory = directory
        report = (try? Data(contentsOf: directory.appendingPathComponent(Self.reportFile))).flatMap { try? JSONDecoder().decode(CensusReport.self, from: $0) }
    }

    var last: CensusReport? { lock.withLock { report } }

    /// Shown until the app ends even if it cannot be saved.
    func save(_ report: CensusReport) {
        lock.withLock { self.report = report }
        try? write(report, to: Self.reportFile)
    }

    func keep(_ block: ReceiverBlock, readAt date: Date) {
        try? write(BlockFile(readAt: date.ISO8601Format(), block: block.hex), to: Self.blockFile)
    }

    /// Nil if there is none, or it is no block.
    func knownBlock() -> KnownBlock? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(Self.blockFile)),
            let file = try? JSONDecoder().decode(BlockFile.self, from: data), let readAt = try? Date(file.readAt, strategy: .iso8601),
            let bytes = ReceiverBlock.bytes(ofHex: file.block), bytes.count == ReceiverBlock.size, bytes.suffix(2) == ReceiverBlock.trailer
        else { return nil }
        return KnownBlock(bytes: bytes, readAt: readAt)
    }

    private func write(_ value: some Encodable, to name: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try encoder.encode(value).write(to: directory.appendingPathComponent(name), options: .atomic)
    }
}
