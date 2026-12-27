import Foundation
import Hi75Core

// The way of a config block over the 2.4G receiver, from the frames that were read to the frames that
// are written. Every type here can only be made from the one before it:
//
//   frames → ReceiverAssembly → ReceiverBlock → ReceiverBaseline → ReceiverTarget → ReceiverPacket
//
// SAFETY: the initializers are `fileprivate` on purpose. A block from a file, from the cable, from
// Bluetooth or put together from pieces of different moments has no way in; see `SafetyTests`. What is
// written over Bluetooth has types of its own, in `BluetoothConfig.swift`.

/// Everything that can be written to a wireless keyboard: one packet of its own config.
enum WirelessWrite: UInt8, CaseIterable {
    case config = 0x04
}

/// The 128 bytes of one whole read over the receiver: all ten packets, nothing filled in.
public struct ReceiverBlock: Equatable, Sendable {
    public static let size = WirelessRead.config.payloadLength
    static let trailer: [UInt8] = [0x5A, 0xA5]

    public let bytes: [UInt8]
    /// When the request went out, and when the last packet was in.
    let startedAt: TimeInterval
    let endedAt: TimeInterval

    fileprivate init?(_ bytes: [UInt8], startedAt: TimeInterval, endedAt: TimeInterval) {
        guard bytes.count == Self.size, bytes.suffix(2) == Self.trailer else { return nil }
        self.bytes = bytes
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    /// Two digits a byte, without spaces.
    var hex: String { Self.hex(bytes) }

    static func hex(_ bytes: [UInt8]) -> String { Hex.string(bytes).replacingOccurrences(of: " ", with: "") }

    /// What `hex` made, to compare with. Bytes, and never a block again.
    static func bytes(ofHex text: String) -> [UInt8]? {
        let digits = Array(text)
        guard digits.count.isMultiple(of: 2) else { return nil }
        let bytes = stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
        return bytes.count * 2 == digits.count ? bytes : nil
    }

    static func changes(from before: [UInt8], to after: [UInt8]) -> [ByteChange] {
        zip(before, after).enumerated().compactMap { $1.0 == $1.1 ? nil : ByteChange(offset: $0, before: $1.0, after: $1.1) }
    }
}

/// The replies to one request and at most two repeats of it.
struct ReceiverAssembly {
    static let packetCount = PartialWirelessConfig.packetCount

    private var parts: [Int: [UInt8]] = [:]
    private let startedAt: TimeInterval
    private var endedAt: TimeInterval
    /// The same packet came twice, with different bytes.
    private(set) var isContradicted = false
    private(set) var hasError = false
    /// The packets that came after each request.
    private(set) var attempts: [[Int]] = [[]]

    init(startedAt: TimeInterval) {
        self.startedAt = startedAt
        endedAt = startedAt
    }

    mutating func beginAnotherAttempt() { attempts.append([]) }

    /// Takes in one frame; false if it is no packet of a config reply.
    mutating func add(_ frame: [UInt8], at time: TimeInterval) -> Bool {
        guard let packet = WirelessPacket(frame), packet.command & 0x7F == WirelessRead.config.rawValue else { return false }
        guard packet.command == WirelessRead.config.rawValue, !packet.hasError else {
            hasError = true
            return true
        }
        guard packet.sub == 0, packet.count == Self.packetCount, (0..<Self.packetCount).contains(packet.index),
            packet.payload.count == min(WirelessFrame.maxPayload, ReceiverBlock.size - packet.index * WirelessFrame.maxPayload)
        else { return false }
        if let known = parts[packet.index], known != packet.payload { isContradicted = true }
        parts[packet.index] = packet.payload
        attempts[attempts.count - 1] = Set(attempts[attempts.count - 1] + [packet.index]).sorted()
        endedAt = time
        return true
    }

    var isEmpty: Bool { parts.isEmpty }
    /// All packets are there, good or bad.
    var isWhole: Bool { parts.count == Self.packetCount }
    var isSpoiled: Bool { isContradicted || hasError }

    /// The block, if all of it is there and nothing speaks against it.
    var block: ReceiverBlock? {
        let bytes = (0..<Self.packetCount).compactMap { parts[$0] }
        guard !isSpoiled, bytes.count == Self.packetCount else { return nil }
        return ReceiverBlock(bytes.flatMap { $0 }, startedAt: startedAt, endedAt: endedAt)
    }
}

/// What the keyboard holds, read twice with the same result. Every write begins with one.
struct ReceiverBaseline {
    /// Between the end of the first read and the start of the second.
    static let apart: TimeInterval = 0.5

    let block: ReceiverBlock

    init?(_ first: ReceiverBlock, _ second: ReceiverBlock) {
        guard first.bytes == second.bytes, second.startedAt - first.endedAt >= Self.apart else { return nil }
        block = second
    }
}

/// A block that may be sent: the baseline, or the baseline with an edit.
struct ReceiverTarget {
    let bytes: [UInt8]

    /// For putting things back, and for writing what is there already.
    init(_ baseline: ReceiverBaseline) { bytes = baseline.block.bytes }

    /// `edit` has a guard of its own, in `ReceiverEditing`. This looks once more at what must never
    /// change: the length, the end mark and the two bytes about the link and the firmware.
    init(_ baseline: ReceiverBaseline, edit: ([UInt8]) throws -> [UInt8]) throws {
        let before = baseline.block.bytes
        let after = try edit(before)
        let untouchable = [14, 25, 126, 127]
        guard after.count == before.count else { throw Hi75Error.editOutOfBounds(untouchable) }
        let stray = untouchable.filter { after[$0] != before[$0] }
        guard stray.isEmpty else { throw Hi75Error.editOutOfBounds(stray) }
        bytes = after
    }

    static let packetCount = ReceiverAssembly.packetCount

    /// The offsets packet `index` carries.
    static func range(ofPacket index: Int) -> Range<Int> {
        let start = index * WirelessFrame.maxPayload
        return start..<min(start + WirelessFrame.maxPayload, ReceiverBlock.size)
    }

    func packet(_ index: Int) -> ReceiverPacket { ReceiverPacket(index: index, payload: bytes[Self.range(ofPacket: index)]) }
}

/// One frame of a config write:
/// `[13][04][packet count 0A][index][sub 0 << 4 | length][14 bytes, zeros after the end][checksum]`.
/// By a capture of the vendor's app (research/wireless-write-study.md, row 3.1).
public struct ReceiverPacket: Equatable, Sendable {
    public let index: Int
    public let frame: [UInt8]

    fileprivate init(index: Int, payload: ArraySlice<UInt8>) {
        self.index = index
        frame = Self.frame(index: index, payload: payload)
    }

    /// Plain bytes, which nothing can send; for this packet and `BluetoothPacket`.
    static func frame(index: Int, payload: ArraySlice<UInt8>) -> [UInt8] {
        let used = [
            WirelessFrame.reportNumber, WirelessWrite.config.rawValue, UInt8(ReceiverTarget.packetCount), UInt8(index), UInt8(payload.count),
        ] + payload
        let body = used + [UInt8](repeating: 0, count: WirelessFrame.checksumIndex - used.count)
        return body + [WirelessFrame.checksum(body)]
    }

    public enum Answer: Equatable, Sendable {
        /// The keyboard sends the frame back as it got it.
        case echo
        /// Bit 7 set in the command or in the count.
        case refusal(OtherReply)
        /// Sent back, but not as it was sent.
        case different(OtherReply)
    }

    /// The whole frame of an answer that is not the echo, for the log and the journal.
    ///
    /// PRIVACY: only `answer(in:)` makes one, from a report that passed `VendorReportFilter`, is a
    /// sound `WirelessPacket` and answers the write command. No other report can become one.
    public struct OtherReply: Equatable, Sendable, Encodable {
        private let frame: [UInt8]

        fileprivate init(_ frame: [UInt8]) { self.frame = frame }

        var text: String { Hex.string(frame) }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(text)
        }
    }

    /// Nil for a frame that says nothing about this packet.
    func answer(in frame: [UInt8]) -> Answer? { Self.answer(in: frame, to: self.frame, index: index) }

    static func answer(in frame: [UInt8], to sent: [UInt8], index: Int) -> Answer? {
        guard let packet = WirelessPacket(frame), packet.command & 0x7F == WirelessWrite.config.rawValue else { return nil }
        if packet.command != WirelessWrite.config.rawValue || packet.hasError { return .refusal(OtherReply(frame)) }
        if frame == sent { return .echo }
        return packet.index == index ? .different(OtherReply(frame)) : nil // a late one of an earlier packet
    }
}
