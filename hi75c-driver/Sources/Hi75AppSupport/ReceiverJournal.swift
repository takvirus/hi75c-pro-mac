import Foundation
import Hi75Core

/// What was being written. The raw values are stored; never rename one.
public enum ReceiverWriteKind: String, Codable, Sendable {
    /// The lighting, as a whole block.
    case fullWrite
    /// The experiments of round 2. Journals of 0.11.0 also have X1 and X2, of round 1.
    case y1 = "Y1", y2 = "Y2", y3 = "Y3"
    /// Putting back what was there before.
    case undo
}

/// How it ended. The raw values are stored, and the page has a text for each; never rename one.
public enum ReceiverVerdict: String, Codable, CaseIterable, Sendable {
    // A whole block:
    /// Read back as it was meant to be.
    case written
    /// Not read back as meant. For the lighting an undo follows, whose own verdict says how things are.
    case notVerified
    /// The old settings were there all along.
    case unchanged
    /// The old settings are back.
    case undone
    /// Nobody knows what the keyboard holds now.
    case unknown
    // A lone packet, in round 1 of the lab. No longer given, and still in the lab's file:
    case asExpected, ignored
    // An experiment:
    /// Nothing changed, and the keyboard did not confirm every packet. Proves nothing.
    case unconfirmed
    /// Something that no explanation was foreseen for.
    case unexpected
    /// The write took effect, and the packet that was left out kept its value.
    case kept
    /// The same, and it was not taken from the lone packet sent before: the keyboard filled the gap with
    /// its stored settings.
    case fromStored
    /// The gap was filled with the lone packet.
    case fromLastSent
    /// Every packet was confirmed and nothing changed: the keyboard wants all ten.
    case notApplied
}

/// How one packet went.
struct PacketReport: Encodable, Equatable, Sendable {
    let index: Int
    var sends = 0
    var echoed = false
    /// From sending it to its echo.
    var echoMs: Int?
    var refused = false
    /// What macOS said to the sending. Noted over Bluetooth only, where a packet goes out once.
    var sendStatus: Int32?
    /// What came back instead of the echo, in order.
    var otherReplies: [ReceiverPacket.OtherReply] = []
}

/// A look at the config after a write: the block, or why there is none.
struct ReadBack: Equatable, Sendable {
    let block: ReceiverBlock?
    let gap: ReceiverRead.Gap?
    /// What the lab calls it: R1, R2 and so on.
    var name: String?
}

/// `wireless-writes.jsonl` in the support folder: a line before each write over the receiver or over
/// Bluetooth, and one after it. For people to read when something went wrong.
///
/// SAFETY: this is not a backup. The entries can be encoded and not decoded, and nothing in the
/// package opens the file for reading its content; `SafetyTests` pins both.
public final class ReceiverJournal: @unchecked Sendable {
    public static let fileName = "wireless-writes.jsonl"

    enum Phase: String, Encodable { case started, ended }

    struct Attempt: Encodable {
        let packets: [PacketReport]
        let readBacks: [Look]
    }

    struct Look: Encodable {
        var name: String?
        var block: String?
        var reason: String?

        init(_ readBack: ReadBack) {
            name = readBack.name
            block = readBack.block?.hex
            reason = readBack.gap?.rawValue
        }
    }

    struct Entry: Encodable {
        /// The same in both lines of one write.
        let id: String
        let phase: Phase
        let time: String
        let toolVersion: String
        let link: String
        let kind: ReceiverWriteKind
        let before: String
        let intended: String
        /// The block a lone packet before the write was taken from.
        let lone: String?
        var attempts: [Attempt]?
        /// Unasked frames: type, a, b, c.
        var events: [String]?
        var verdict: ReceiverVerdict?
    }

    /// The same for a write over Bluetooth.
    struct BluetoothEntry: Encodable {
        let id: String
        let phase: Phase
        let time: String
        let toolVersion: String
        var link = "bluetooth"
        let kind: BluetoothOrder
        let before: String
        let intended: String
        /// Where each of the ten packets came from.
        let origins: [BluetoothBlock.Origin]
        var packets: [PacketReport]?
        var reads: [BluetoothRun.Read]?
        var events: [BluetoothRun.Event]?
        /// Nil also when not one packet went out.
        var verdict: BluetoothEnd?
    }

    /// A whole read after changes of the lighting over Bluetooth that nothing explains, and the owner's yes to going on from it.
    struct BluetoothReviewEntry: Encodable {
        enum Kind: String, Encodable { case needed = "review_needed", given = "review_given" }

        let id: String
        let time: String
        let toolVersion: String
        let link = "bluetooth"
        let kind: Kind
        let readAt: String
        let changes: [ByteChange]
    }

    /// The cable was seen, which ended a hold on the lighting over Bluetooth.
    struct BluetoothReleaseEntry: Encodable {
        enum Hold: String, Encodable { case unclear, review }

        let id: String
        let time: String
        let toolVersion: String
        let link = "bluetooth"
        let kind = "released_by_cable"
        let hold: Hold
        let since: String
    }

    private let url: URL
    private let date: () -> Date

    public init(directory: URL, date: @escaping () -> Date = { Date() }) {
        url = directory.appendingPathComponent(Self.fileName)
        self.date = date
    }

    /// Notes what is about to be written. Throws when it cannot be noted; then nothing may be sent.
    func start(_ kind: ReceiverWriteKind, before: [UInt8], intended: [UInt8], lone: [UInt8]? = nil) throws -> Entry {
        let entry = Entry(
            id: UUID().uuidString, phase: .started, time: stamp(), toolVersion: ReceiverEditing.toolVersion, link: "receiver", kind: kind,
            before: ReceiverBlock.hex(before), intended: ReceiverBlock.hex(intended), lone: lone.map(ReceiverBlock.hex))
        try append(entry)
        return entry
    }

    func end(_ started: Entry, attempts: [Attempt], events: [WirelessEvent], verdict: ReceiverVerdict) throws {
        var entry = Entry(
            id: started.id, phase: .ended, time: stamp(), toolVersion: started.toolVersion, link: started.link, kind: started.kind,
            before: started.before, intended: started.intended, lone: started.lone)
        entry.attempts = attempts
        entry.events = events.map(\.text)
        entry.verdict = verdict
        try append(entry)
    }

    func start(_ order: BluetoothOrder, before: BluetoothBlock, intended: BluetoothTarget) throws -> BluetoothEntry {
        let entry = BluetoothEntry(
            id: UUID().uuidString, phase: .started, time: stamp(), toolVersion: ReceiverEditing.toolVersion, kind: order,
            before: ReceiverBlock.hex(before.bytes), intended: ReceiverBlock.hex(intended.bytes), origins: before.origins)
        try append(entry)
        return entry
    }

    func end(
        _ started: BluetoothEntry, packets: [PacketReport], reads: [BluetoothRun.Read], events: [BluetoothRun.Event], verdict: BluetoothEnd?
    ) throws {
        try append(BluetoothEntry(
            id: started.id, phase: .ended, time: stamp(), toolVersion: started.toolVersion, kind: started.kind, before: started.before,
            intended: started.intended, origins: started.origins, packets: packets, reads: reads, events: events, verdict: verdict))
    }

    func note(_ kind: BluetoothReviewEntry.Kind, _ review: BluetoothReview) throws {
        try append(BluetoothReviewEntry(
            id: UUID().uuidString, time: stamp(), toolVersion: ReceiverEditing.toolVersion, kind: kind, readAt: review.readAt, changes: review.changes))
    }

    func noteCable(ended hold: BluetoothReleaseEntry.Hold, since: String) throws {
        try append(BluetoothReleaseEntry(id: UUID().uuidString, time: stamp(), toolVersion: ReceiverEditing.toolVersion, hold: hold, since: since))
    }

    private func stamp() -> String { date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }

    /// Only ever adds to the end.
    private func append(_ entry: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let line = try encoder.encode(entry) + Data("\n".utf8)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url, options: .withoutOverwriting) }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: line)
        try file.synchronize()
    }
}
