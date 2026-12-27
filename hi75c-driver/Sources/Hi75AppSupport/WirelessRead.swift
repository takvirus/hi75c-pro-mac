import Hi75Core

/// Everything the probe and the app can ask a wireless keyboard: two reads. The one thing that can be
/// written is a packet of the config: `ReceiverPacket`, and `BluetoothPacket` in the Lab tab.
///
/// SAFETY: writing over the wireless channel has reportedly forced a keyboard of this family to
/// be reflashed (research/protocol-survey.md, L1561-1562). `SafetyTests` goes red if this set changes.
public enum WirelessRead: UInt8, CaseIterable, Sendable {
    case battery = 0x4A
    case config = 0x44

    /// The names used on the command line.
    public var name: String {
        switch self {
        case .battery: return "battery"
        case .config: return "config"
        }
    }

    public init?(name: String) {
        guard let match = Self.allCases.first(where: { $0.name == name }) else { return nil }
        self = match
    }

    /// Payload sizes from the survey's table of commands (L1440-1448).
    public var payloadLength: Int {
        switch self {
        case .battery: return 2
        case .config: return 128
        }
    }

    public var replySeconds: Int {
        switch self {
        case .battery: return 2
        case .config: return 5
        }
    }
}

/// The 20-byte frame of the 2.4G receiver, which the keyboard takes over Bluetooth as well.
public enum WirelessFrame {
    public static let reportNumber: UInt8 = 0x13
    public static let length = 20
    static let checksumIndex = 19
    static let payloadStart = 5
    static let maxPayload = 14

    /// `encodePacket(cmd, 0, 0)` of OpenLeobog, src/services/wirelessProtocol.ts L69-103 as quoted
    /// in research/protocol-survey.md section 5 (L1235-1272), with the report id in front:
    /// `[13][cmd][packet count 1][packet index 0][sub 0 << 4 | length 0][14 zeros][checksum]`.
    public static func request(_ read: WirelessRead) -> [UInt8] {
        let used = [reportNumber, read.rawValue, 1, 0, 0]
        let body = used + [UInt8](repeating: 0, count: checksumIndex - used.count)
        return body + [checksum(body)]
    }

    /// Bytes 0...18 added up, the report id among them.
    static func checksum(_ body: some Sequence<UInt8>) -> UInt8 { body.reduce(0, &+) }

    /// Whether a device has the vendor-defined output report the frame was made for.
    public static func fits(_ fields: [HIDField]) -> Bool {
        let output = fields.filter { $0.kind == .output && $0.reportID == reportNumber }
        return !output.isEmpty && output.allSatisfy { $0.usagePages.allSatisfy(HIDReportLayout.isVendorPage) }
            && output.reduce(0) { $0 + $1.bits } == (length - 1) * 8
    }
}

/// One reply frame, checked as `decodePacket` does (same file, L119-142).
struct WirelessPacket: Equatable {
    let command: UInt8
    let count: Int
    let index: Int
    let sub: UInt8
    let hasError: Bool
    let payload: [UInt8]

    init?(_ frame: [UInt8]) {
        guard frame.count == WirelessFrame.length, frame[0] == WirelessFrame.reportNumber,
            frame[WirelessFrame.checksumIndex] == WirelessFrame.checksum(frame.dropLast())
        else { return nil }
        let size = Int(frame[4] & 0x0F)
        guard size <= WirelessFrame.maxPayload else { return nil }
        command = frame[1]
        count = Int(frame[2] & 0x7F)
        hasError = frame[2] & 0x80 != 0
        index = Int(frame[3])
        sub = frame[4] >> 4
        payload = Array(frame[WirelessFrame.payloadStart..<WirelessFrame.payloadStart + size])
    }

    /// Nil also for any other frame: the keyboard sends some unasked.
    init?(_ frame: [UInt8], replyTo read: WirelessRead) {
        self.init(frame)
        guard command == read.rawValue, sub == 0, !hasError else { return nil }
    }
}

/// A frame the keyboard sends unasked: a change of its battery, of its link or of its own settings.
/// Noted in the log, and never taken for an answer.
public struct WirelessEvent: Equatable, Sendable {
    static let command: UInt8 = 0x0A
    /// The type sent about a second after the settings were stored, by what other projects saw
    /// (research/wireless-write-study.md, rows 6.3 to 6.5).
    static let stored: UInt8 = 7

    public let type: UInt8
    public let a: UInt8
    public let b: UInt8
    public let c: UInt8

    init?(_ frame: [UInt8]) {
        guard let packet = WirelessPacket(frame), packet.command == Self.command, packet.count == 1, packet.index == 0,
            packet.sub == 0, !packet.hasError, packet.payload.count == 4
        else { return nil }
        (type, a, b, c) = (packet.payload[0], packet.payload[1], packet.payload[2], packet.payload[3])
    }

    var text: String { Hex.string([type, a, b, c]) }
}

/// What the replies to one request add up to. Nothing is filled in: a gap means no payload.
public struct WirelessReply: Codable, Equatable, Sendable {
    public private(set) var matchingPackets = 0
    public private(set) var problem: String?
    public private(set) var payload: String?
    public private(set) var payloadLength: Int?
    public private(set) var endsWith5AA5: Bool?
    public private(set) var cfg10: Int?
    public private(set) var cfg27: Int?
    public private(set) var batteryPercent: Int?
    public private(set) var isCharging: Bool?

    public init(frames: [[UInt8]], to read: WirelessRead) {
        let packets = frames.compactMap(WirelessPacket.init).filter { $0.command == read.rawValue && $0.sub == 0 }
        matchingPackets = packets.count
        let bytes: [UInt8]
        do { bytes = try Self.reassemble(packets) } catch {
            problem = error.text
            return
        }
        payload = Hex.string(bytes)
        payloadLength = bytes.count
        guard bytes.count == read.payloadLength else {
            problem = "expected \(read.payloadLength) bytes, got \(bytes.count)"
            return
        }
        switch read {
        case .battery:
            batteryPercent = Int(bytes[0])
            isCharging = bytes[1] & 0x10 != 0
        case .config:
            endsWith5AA5 = bytes.suffix(2) == [0x5A, 0xA5]
            cfg10 = Int(bytes[10])
            cfg27 = Int(bytes[27])
        }
    }

    private struct Failure: Error { let text: String }

    private static func reassemble(_ packets: [WirelessPacket]) throws(Failure) -> [UInt8] {
        guard let count = packets.first?.count else { throw Failure(text: "no reply in the expected shape") }
        guard !packets.contains(where: \.hasError) else { throw Failure(text: "the device set the error bit") }
        guard packets.allSatisfy({ $0.count == count }) else { throw Failure(text: "packet counts differ") }
        var parts: [Int: [UInt8]] = [:]
        for packet in packets {
            if let known = parts[packet.index], known != packet.payload {
                throw Failure(text: "packet \(packet.index) came twice with different data")
            }
            parts[packet.index] = packet.payload
        }
        let missing = (0..<count).filter { parts[$0] == nil }
        guard count > 0, missing.isEmpty else { throw Failure(text: "missing packets \(missing) of \(count)") }
        guard parts.count == count else { throw Failure(text: "packet index beyond the count of \(count)") }
        return (0..<count).flatMap { parts[$0]! }
    }
}
