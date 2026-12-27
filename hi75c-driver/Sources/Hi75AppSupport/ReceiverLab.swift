import Foundation
import Hi75Core

/// Whether round 2 may run at all.
///
/// SAFETY: false, by decision. Leaving a packet out always leaves a gap in the numbers. Nobody has ruled
/// out a firmware that empties its buffer when it meets one and still applies what comes after it: that
/// would make a block of zeros the settings. A write of all ten packets is measured to work and stays.
/// `SafetyTests` pins this. The page has no buttons for round 2; they would have to be made first.
enum LabRound2 {
    static let isOpen = false
}

/// Without one `ReceiverWriter` runs no experiment.
struct LabPermit {
    init?(isOpen: Bool) { guard isOpen else { return nil } }
}

/// Round 2 of the experiments: what becomes of a packet that is left out of a write. This table is all
/// there is of them. Round 1, with lone packets, is over; see `ConcludedExperiment`.
///
/// SAFETY: the experiments are to touch no setting but the effect and the slots of effects 7 to 13. So
/// packet 5, which holds nothing but those slots, is the only one ever left out, and no last packet goes
/// out without all the others right before it. One firmware that can be thought of breaks this rule all
/// the same; it is why `LabRound2` is closed.
/// `SafetyTests` pins the table, and goes red for an experiment it does not know.
public enum LabExperiment: String, CaseIterable, Codable, Sendable {
    case y1 = "Y1", y2 = "Y2", y3 = "Y3"

    struct Plan {
        /// Sent alone before the write, with another brightness, and followed by a read.
        let lone: Int?
        /// The packets of the write, in the order they go out. The first has another effect; all else in
        /// them is as it was read.
        let write: [Int]
        /// What it says when the write took effect and the missing packet kept its value.
        let kept: ReceiverVerdict
        /// What the one before must have shown before this one may run.
        let opensAfter: (experiment: LabExperiment, verdict: ReceiverVerdict)?
        /// The owner has to switch the keyboard off and on, and say so.
        let needsRestart: Bool
        let kind: ReceiverWriteKind
    }

    /// Bytes 70 to 83: brightness, speed and colour of effects 7 to 13.
    static let missingPacket = 5

    /// All ten but `missingPacket`, in whose place the one before it goes out once more, as if its echo
    /// had been lost. A keyboard that puts packets one behind the other, not by their index, would
    /// otherwise move everything that follows by 14 bytes.
    static let writeWithAGap = [0, 1, 2, 3, 4, 4, 6, 7, 8, 9]

    static let table: [LabExperiment: Plan] = [
        .y1: Plan(lone: nil, write: writeWithAGap, kept: .kept, opensAfter: nil, needsRestart: false, kind: .y1),
        .y2: Plan(lone: missingPacket, write: writeWithAGap, kept: .fromStored, opensAfter: (.y1, .kept), needsRestart: false, kind: .y2),
        .y3: Plan(lone: nil, write: writeWithAGap, kept: .kept, opensAfter: (.y2, .fromStored), needsRestart: true, kind: .y3),
    ]

    var plan: Plan { Self.table[self]! }

    /// The blocks an experiment takes its packets from. Both are the baseline with one edit.
    struct Targets {
        /// With another effect. What the keyboard is to hold in the end.
        let write: ReceiverTarget
        /// With another brightness, inside the lone packet.
        let lone: ReceiverTarget?

        /// What the keyboard holds if it fills the gap with the lone packet it was sent before. Only to
        /// compare with; there is no way from here to a packet.
        var writeWithLone: [UInt8]? {
            lone.map {
                let range = ReceiverTarget.range(ofPacket: LabExperiment.missingPacket)
                return Array(write.bytes[..<range.lowerBound] + $0.bytes[range] + write.bytes[range.upperBound...])
            }
        }
    }

    func targets(from baseline: ReceiverBaseline, _ editing: ReceiverEditing) throws -> Targets {
        func confined(_ target: ReceiverTarget, to index: Int) throws -> ReceiverTarget {
            let range = ReceiverTarget.range(ofPacket: index)
            let stray = ReceiverBlock.changes(from: baseline.block.bytes, to: target.bytes).map(\.offset).filter { !range.contains($0) }
            guard stray.isEmpty else { throw Hi75Error.editOutOfBounds(stray) }
            return target
        }
        return Targets(
            write: try confined(ReceiverTarget(baseline, edit: editing.otherEffect), to: 0),
            lone: try plan.lone.map { index in
                let range = ReceiverTarget.range(ofPacket: index)
                return try confined(ReceiverTarget(baseline) { try editing.otherBrightness(on: $0, within: range) }, to: index)
            })
    }

    /// What the reads show, of which the last counts. `reads`: nil for one that did not come whole.
    /// Any read of something that is neither the old block nor one of the two that can be explained is
    /// unexpected, and so is a change after a lone packet, or one that not every packet was confirmed for.
    func verdict(before: [UInt8], targets: Targets, reads: [[UInt8]?], isEchoed: Bool) -> ReceiverVerdict {
        guard let end = reads.last ?? nil else { return .unexpected }
        if plan.lone != nil, reads.first != before { return .unexpected }
        let whole = reads.compactMap { $0 }
        let withLone = targets.writeWithLone
        guard whole.allSatisfy({ $0 == before || $0 == targets.write.bytes || $0 == withLone }) else { return .unexpected }
        guard isEchoed else { return whole.allSatisfy { $0 == before } ? .unconfirmed : .unexpected }
        return end == before ? .notApplied : end == targets.write.bytes ? plan.kept : .fromLastSent
    }
}

/// What one experiment showed. Kept in `wireless-lab.json`, and shown by the page.
public struct LabRun: Codable, Equatable, Sendable {
    public struct Packet: Codable, Equatable, Sendable {
        public let index: Int
        /// Sent alone, before the write.
        public let isLone: Bool
        public let isEchoed: Bool
        public let isRefused: Bool
        /// From sending it to its echo.
        @Nullable public var echoMs: Int?
    }

    public struct Read: Codable, Equatable, Sendable {
        /// R1, R2 and so on, as in the log and the journal.
        public let name: String
        /// From the last packet to the request.
        public let afterMs: Int
        /// The bytes that differ from before, or why there was no whole read.
        @Nullable public var changes: [ByteChange]?
        @Nullable public var gap: String?
    }

    public struct Event: Codable, Equatable, Sendable {
        public let text: String
        /// Since the packet that went out last.
        public let afterMs: Int
    }

    /// That the keyboard was switched off and on: by the word of the owner, and what the app itself saw
    /// since the experiment before.
    public struct Restart: Codable, Equatable, Sendable {
        public let isAttested: Bool
        public let seen: [LabSighting]
    }

    public let experiment: LabExperiment
    public let time: String
    /// What the write was to change, and the lone packet before it.
    public let intended: [ByteChange]
    @Nullable public var lone: [ByteChange]?
    /// In the order they went out.
    public let packets: [Packet]
    public let reads: [Read]
    public let events: [Event]
    public let verdict: ReceiverVerdict
    /// How putting things back went, where it was needed.
    @Nullable public var undo: ReceiverVerdict?
    @Nullable public var restart: Restart?
}

/// Something that bears on whether the keyboard was off between Y2 and Y3.
public struct LabSighting: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// A read the keyboard did not answer.
        case silence
        /// The keyboard said that its link came or went.
        case linkEvent = "link_event"
        /// The lighting was written. After the restart that would fill the keyboard's memory anew.
        case write
    }

    public let kind: Kind
    public let time: String

    init?(_ entry: WirelessLogEntry, at date: Date) {
        switch entry {
        case .asleep: kind = .silence
        case .event(let event) where event.type == 2: kind = .linkEvent
        case .writeEnded(.fullWrite, _): kind = .write
        default: return nil
        }
        time = date.ISO8601Format()
    }
}

/// Round 1: a lone packet, resent unchanged (X1) or with another effect (X2). The keyboard confirmed it
/// and did not apply it, so X3 and X4 were never run. None can be run any more.
public enum ConcludedExperiment: String, CaseIterable, Codable, Sendable {
    case x1 = "X1", x2 = "X2", x3 = "X3", x4 = "X4"
}

/// What an experiment of round 1 showed, as 0.11.0 stored it.
public struct LabResult: Codable, Equatable, Sendable {
    /// What a read showed: the bytes that differ from before, or why there was no whole read.
    public struct Look: Codable, Equatable, Sendable {
        @Nullable public var changes: [ByteChange]?
        @Nullable public var gap: String?
    }

    public let experiment: ConcludedExperiment
    public let time: String
    /// What was to change.
    public let intended: [ByteChange]
    public let sends: Int
    public let isEchoed: Bool
    public let isRefused: Bool
    /// About 0.6 s after the packet, and 2.5 s after it.
    public let early: Look
    public let late: Look
    public let events: [String]
    public let verdict: ReceiverVerdict
    /// How putting things back went; only after an unexpected outcome.
    @Nullable public var undo: ReceiverVerdict?
}

/// What the lab remembers between two starts of the app. The keys `isLocked`, `running`, `results` and
/// `lastIntended` are those of 0.11.0, whose file has to go on being read.
struct LabMemory: Codable, Equatable {
    /// For good: this build never unlocks it.
    var isLocked = false
    /// The name of an experiment. Set before the first packet goes out and cleared when the outcome is known.
    var running: String?
    /// Round 1. Nothing is added.
    var results: [LabResult] = []
    /// Round 2: the latest of each experiment. Nil in a file from before.
    var runs: [LabRun]?
    /// Since Y2 ended, the latest few.
    var sightings: [LabSighting]?
    /// What the last experiment was to make of the block: for comparing with what is read later, on
    /// this page and nowhere else.
    var lastIntended: Intended?

    struct Intended: Codable, Equatable {
        /// The name of an experiment, of either round.
        let experiment: String
        let block: String
    }

    static let maxSightings = 20

    func run(of experiment: LabExperiment) -> LabRun? { runs?.last { $0.experiment == experiment } }

    /// Whether everything before `experiment` showed what it has to.
    func isOpen(_ experiment: LabExperiment) -> Bool {
        guard let (previous, verdict) = experiment.plan.opensAfter else { return true }
        return run(of: previous)?.verdict == verdict && isOpen(previous)
    }

    mutating func note(_ run: LabRun) {
        runs = (runs ?? []).filter { $0.experiment != run.experiment } + [run]
        if run.experiment == .y2 { sightings = nil }
    }

    /// False if there is nothing to keep: only what comes between Y2 and Y3 matters.
    mutating func note(_ sighting: LabSighting) -> Bool {
        guard run(of: .y2) != nil else { return false }
        sightings = ((sightings ?? []) + [sighting]).suffix(Self.maxSightings)
        return true
    }
}

/// `wireless-lab.json` in the support folder.
public final class LabStore: @unchecked Sendable {
    public static let fileName = "wireless-lab.json"

    private let url: URL

    public init(directory: URL) { url = directory.appendingPathComponent(Self.fileName) }

    /// No file: nothing was tried yet. One that cannot be read, or that says an experiment never came
    /// to its end, may hide a bad outcome: locked.
    func load() -> LabMemory {
        guard FileManager.default.fileExists(atPath: url.path) else { return LabMemory() }
        guard let data = try? Data(contentsOf: url), var memory = try? JSONDecoder().decode(LabMemory.self, from: data) else {
            return LabMemory(isLocked: true)
        }
        if memory.running != nil { memory.isLocked = true }
        return memory
    }

    func save(_ memory: LabMemory) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(memory).write(to: url, options: .atomic)
    }
}
