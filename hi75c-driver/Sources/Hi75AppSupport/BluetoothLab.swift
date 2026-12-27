import Foundation
import Hi75Core

/// The two experiments that write over Bluetooth. What else may be written there is in `BluetoothOrder`.
///
/// SAFETY: `SafetyTests` pins the table, and goes red for an experiment it does not know. The packets
/// are in `BluetoothOrder`, and always all ten.
public enum BluetoothExperiment: String, CaseIterable, Codable, Sendable {
    /// The settings sent back as they are.
    case b1 = "B1"
    /// The same with another effect.
    case b2 = "B2"

    struct Plan {
        let changesEffect: Bool
        /// What it says when all went as hoped.
        let good: BluetoothVerdict
        /// The one that has to have gone well before, by its verdict and by a whole read over the receiver.
        let opensAfter: BluetoothExperiment?
    }

    static let table: [BluetoothExperiment: Plan] = [
        .b1: Plan(changesEffect: false, good: .nothingWrongSeen, opensAfter: nil),
        .b2: Plan(changesEffect: true, good: .applied, opensAfter: .b1),
    ]

    var plan: Plan { Self.table[self]! }

    /// While it is on, another effect would change byte 9 as well.
    static let effectThatHoldsAFlag: UInt8 = 18

    /// Reads the calibration from the disk.
    func target(from block: BluetoothBlock, _ editing: ReceiverEditing) throws -> BluetoothTarget {
        plan.changesEffect ? try BluetoothTarget(block, effect: editing.otherEffect) : BluetoothTarget(block)
    }

    /// What it all adds up to. `sent`: the packets that went out; `isEchoed`: every one of them came back
    /// as it was sent. `reads`: the packets each read brought, in order.
    func verdict(before: [UInt8], intended: [UInt8], sent: [Int], isEchoed: Bool, reads: [[BluetoothRun.Read.Packet]]) -> BluetoothVerdict {
        func shows(_ block: [UInt8], _ packet: BluetoothRun.Read.Packet) -> Bool { packet.payload == ReceiverBlock.hex(Array(block[ReceiverTarget.range(ofPacket: packet.index)])) }
        let seen = reads.flatMap { $0 }
        guard seen.allSatisfy({ shows(before, $0) || shows(intended, $0) }) else { return .unexpected }
        let isLastSent = sent.contains(PartialWirelessConfig.packetCount - 1)
        guard BluetoothReadyTarget.mustArrive.isSubset(of: seen.map(\.index)) else { return isLastSent ? .unknown : .silentEarly }
        let isAsBefore = seen.allSatisfy { shows(before, $0) }
        guard isLastSent else { return isAsBefore ? .notConfirmed : .unexpected }
        // It may still show the old settings at first, but having shown the new ones it has to go on doing so.
        let firstNew = seen.firstIndex { !shows(before, $0) } ?? seen.endIndex
        guard seen[firstNew...].allSatisfy({ shows(intended, $0) }) else { return .unexpected }
        guard isEchoed else { return .unclear }
        return isAsBefore && before != intended ? .notApplied : plan.good
    }
}

/// How an experiment ended. The raw values are stored, and the page has a text for each; never rename one.
public enum BluetoothVerdict: String, Codable, CaseIterable, Sendable {
    /// B1: every packet was confirmed, and what was read afterwards is as it was. Says nothing about
    /// packets 3 and 7, nor whether the keyboard took the write at all.
    case nothingWrongSeen
    /// B2: every packet was confirmed, and the effect changed.
    case applied
    /// B2: every packet was confirmed, and the effect did not change.
    case notApplied
    /// It stopped before the last packet, and what was read is as it was.
    case notConfirmed
    /// The last packet went out and was not confirmed. What was read is not wrong.
    case unclear
    /// It stopped before the last packet, and then too little could be read.
    case silentEarly
    /// The last packet went out, and then too little could be read.
    case unknown
    /// Something else was read than there should be.
    case unexpected

    /// After these nothing is written over Bluetooth any more.
    var locks: Bool { self == .unexpected || self == .unknown }
}

/// What one experiment showed. Kept in `bluetooth-write.json`, and shown by the page.
public struct BluetoothRun: Codable, Equatable, Sendable {
    public struct Packet: Codable, Equatable, Sendable {
        public let index: Int
        public let isEchoed: Bool
        public let isRefused: Bool
        /// What macOS said to the sending. Anything but 0: maybe it never left the Mac.
        public let sendStatus: Int32
        @Nullable public var echoMs: Int?
    }

    public struct Read: Codable, Equatable, Sendable {
        public struct Packet: Codable, Equatable, Sendable {
            public let index: Int
            public let payload: String
        }

        /// From the last packet to the request.
        public let afterMs: Int
        public let packets: [Packet]
    }

    public struct Event: Codable, Equatable, Sendable {
        public let text: String
        /// Since the packet that went out last.
        public let afterMs: Int
    }

    /// The first whole read over the receiver since, which alone shows every packet: over Bluetooth
    /// packets 3 and 7 never come, and 2, 4 and 6 may well stay out of all the reads after a write.
    public struct Check: Codable, Equatable, Sendable {
        /// The raw values are stored, and the page has a text for each; never rename one.
        public enum Kind: String, Codable, CaseIterable, Sendable {
            /// All is as it was to be.
            case asIntended = "as_intended"
            /// All is as it was before: it did not take.
            case asBefore = "as_before"
            /// Neither. Nothing is written over Bluetooth any more.
            case other
        }

        public let readAt: String
        public let kind: Kind
        /// The bytes that are not as intended, but for the one that tells the link.
        public let changes: [ByteChange]
    }

    public let experiment: BluetoothExperiment
    public let time: String
    /// The whole block that was to be there afterwards, to compare with and for nothing else.
    let block: String
    public let intended: [ByteChange]
    /// The packets that were taken from the receiver's read.
    public let carried: [Int]
    /// In the order they went out.
    public let packets: [Packet]
    public let reads: [Read]
    public let events: [Event]
    /// The keyboard said that it stored something, after the last packet.
    public let isStoredSeen: Bool
    public let verdict: BluetoothVerdict
    @Nullable public var check: Check?

    /// Holds a whole read against what was to be there, and against what was there before. Nil if the
    /// stored block is none.
    func check(_ found: ReceiverBlock, readAt date: Date) -> Check? {
        guard let target = ReceiverBlock.bytes(ofHex: block), target.count == ReceiverBlock.size else { return nil }
        var before = target
        for change in intended where before.indices.contains(change.offset) { before[change.offset] = change.before }
        func changes(from block: [UInt8]) -> [ByteChange] {
            ReceiverBlock.changes(from: block, to: found.bytes).filter { $0.offset != BluetoothBlock.linkFlagOffset }
        }
        let kind: Check.Kind = changes(from: target).isEmpty ? .asIntended : changes(from: before).isEmpty ? .asBefore : .other
        return .init(readAt: date.ISO8601Format(), kind: kind, changes: changes(from: target))
    }
}

/// What is remembered of the experiments between two starts of the app.
struct BluetoothMemory: Codable, Equatable {
    /// For good: this build never unlocks it.
    var isLocked = false
    /// The name of a `BluetoothOrder`. Set before the first packet goes out and cleared when the outcome is known.
    var running: String?
    /// The latest of each, the newest last.
    var runs: [BluetoothRun] = []
    // Of the lighting; missing in files made before 0.14.0:
    /// The newest change.
    var lighting: BluetoothLightingRun?
    /// It ended without anyone knowing what the keyboard holds. No change until a whole read tells.
    var unclear: BluetoothUnclearEnd?
    /// No change until the owner says so.
    var review: BluetoothReview?
    /// The bytes for which a whole read after an unclear end locked.
    var lockedFor: [ByteChange]?

    func run(of experiment: BluetoothExperiment) -> BluetoothRun? { runs.last { $0.experiment == experiment } }

    func isOpen(_ experiment: BluetoothExperiment) -> Bool {
        guard let previous = experiment.plan.opensAfter else { return true }
        guard let run = run(of: previous) else { return false }
        return run.verdict == previous.plan.good && run.check?.kind == .asIntended
    }

    mutating func note(_ run: BluetoothRun) {
        runs = runs.filter { $0.experiment != run.experiment } + [run]
        if run.verdict.locks { isLocked = true }
    }

    mutating func note(_ run: BluetoothLightingRun, from target: BluetoothTarget) {
        lighting = run
        if run.outcome == .held {
            unclear = .init(time: run.time, before: ReceiverBlock.hex(target.block.bytes), target: ReceiverBlock.hex(target.bytes))
        }
        if run.outcome == .unexpected { isLocked = true }
    }

    /// Settles an unclear end by a whole read. It has to hold what was there or what was sent, but for
    /// what the owner may have changed since; those two do not differ anywhere else. Anything more
    /// follows a write that went wrong, and locks.
    mutating func settle(_ bytes: [UInt8]) {
        guard let unclear else { return }
        let target = ReceiverBlock.bytes(ofHex: unclear.target).flatMap { $0.count == bytes.count ? $0 : nil }
        let strays = target.map { BluetoothKnown.strays(from: $0, to: bytes) }
        if strays == [] { self.unclear = nil } else { (isLocked, lockedFor) = (true, strays) }
    }

    /// Holds a whole read over the receiver against the newest run, however that ended; false if there
    /// is none, or it had its read already. What a run cannot explain locks, wherever it is: the damage
    /// may be in a packet that Bluetooth did not bring, and the next block would be made from this read.
    mutating func check(_ block: ReceiverBlock, readAt date: Date) -> Bool {
        guard let run = runs.last, run.check == nil else { return false }
        let check = run.check(block, readAt: date)
        runs[runs.count - 1].check = check
        if check == nil || check?.kind == .other { isLocked = true }
        return true
    }
}

/// `bluetooth-write.json` in the support folder.
final class BluetoothStore: Sendable {
    static let fileName = "bluetooth-write.json"

    private let url: URL

    init(directory: URL) { url = directory.appendingPathComponent(Self.fileName) }

    /// No file: nothing was tried yet. One that cannot be read, or that says a write never came
    /// to its end, may hide a bad outcome: locked.
    func load() -> BluetoothMemory {
        guard FileManager.default.fileExists(atPath: url.path) else { return BluetoothMemory() }
        guard let data = try? Data(contentsOf: url), var memory = try? JSONDecoder().decode(BluetoothMemory.self, from: data) else {
            return BluetoothMemory(isLocked: true)
        }
        if memory.running != nil { memory.isLocked = true }
        return memory
    }

    func save(_ memory: BluetoothMemory) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(memory).write(to: url, options: .atomic)
    }
}
