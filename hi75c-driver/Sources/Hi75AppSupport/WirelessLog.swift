import Foundation

/// What `wireless.log` can say.
///
/// PRIVACY: facts about the vendor's own frames and changes of state, nothing else. No case takes
/// text or raw bytes, so nothing typed can get in; `SafetyTests` goes red if one does. The bytes in
/// `block`, `bluetoothConfig`, `event` and the answers to packets come from vendor frames that passed every check, and are
/// settings.
public enum WirelessLogEntry: Equatable, Sendable {
    case started
    case presence(WirelessPresence)
    case access(WirelessAccess)
    case accessRequested(granted: Bool)
    case readStarted(WirelessReadReason)
    case notOpened(WirelessOpenFailure)
    case requested(WirelessRead, status: Int32)
    /// Not sent, or not yet, because of the keys.
    case postponed(WirelessRead)
    case battery(WirelessBattery, latency: TimeInterval)
    case config(packets: [Int], latency: TimeInterval)
    /// The settings in the packets that arrived over Bluetooth.
    case bluetoothConfig(PartialWirelessConfig.LoggedBytes)
    /// One read of the census, by its number, and when each packet came.
    case censusRead(Int, CensusReport.Read)
    case censusEnded(CensusReport)
    case noReply(WirelessRead)
    case asleep
    // Over the 2.4G receiver:
    /// One request for the config and what came of it. `first`: the time to the first packet.
    case configAttempt(Int, packets: [Int], first: TimeInterval?, total: TimeInterval)
    case block(ReceiverBlock)
    case event(WirelessEvent)
    case writeStarted(ReceiverWriteKind)
    /// The `send`th time this packet went out.
    case packetSent(ReceiverPacket, send: Int, status: Int32)
    /// Nil: nothing came. An answer other than the echo is noted with its frame.
    case packetAnswered(ReceiverPacket, ReceiverPacket.Answer?, latency: TimeInterval)
    /// The next read is this one of an experiment.
    case labRead(LabExperiment, number: Int)
    case writeEnded(ReceiverWriteKind, ReceiverVerdict)
    // Writing over Bluetooth:
    case bluetoothWriteStarted(BluetoothOrder)
    case bluetoothPacketSent(BluetoothPacket, status: Int32)
    case bluetoothPacketAnswered(BluetoothPacket, ReceiverPacket.Answer?, latency: TimeInterval)
    /// The next read is this one after the write.
    case bluetoothRead(BluetoothOrder, number: Int)
    /// Nil: not one packet went out.
    case bluetoothWriteEnded(BluetoothOrder, BluetoothEnd?)
    /// The owner let the lighting go on from a whole read that nothing explains.
    case bluetoothReviewed

    /// What an ordinary read says, and the coming and going of the keyboard. Not written for the item alone:
    /// see `WirelessMonitor`. What went wrong, and all about a write, is not routine. An entry that is added
    /// has to say so.
    var isRoutine: Bool {
        switch self {
        case .presence, .readStarted, .postponed, .battery, .config, .bluetoothConfig, .noReply, .asleep, .configAttempt, .block, .event: true
        case .requested(_, let status): status == 0
        case .started, .access, .accessRequested, .notOpened, .censusRead, .censusEnded, .writeStarted, .packetSent, .packetAnswered, .labRead,
            .writeEnded, .bluetoothWriteStarted, .bluetoothPacketSent, .bluetoothPacketAnswered, .bluetoothRead, .bluetoothWriteEnded,
            .bluetoothReviewed: false
        }
    }

    var text: String {
        func ms(_ seconds: TimeInterval) -> String { "\(Int((seconds * 1000).rounded())) ms" }
        func status(_ value: Int32) -> String { HIDProbeReport.Status(value).name + " " + HIDProbeReport.Status(value).code }
        func what(_ answer: ReceiverPacket.Answer?, _ latency: TimeInterval) -> String {
            switch answer {
            case .echo: return "echo after \(ms(latency))"
            case .refusal(let reply): return "refusal after \(ms(latency)): \(reply.text)"
            case .different(let reply): return "different after \(ms(latency)): \(reply.text)"
            case nil: return "none after \(ms(latency))"
            }
        }
        switch self {
        case .started: return "reader started"
        case .presence(let presence): return "keyboard: \(presence.rawValue)"
        case .access(let access): return "access: \(access.name)"
        case .accessRequested(let granted): return "access asked for by the user, macOS returned \(granted)"
        case .readStarted(let reason): return "read: \(reason.rawValue)"
        case .notOpened(.notGranted): return "not opened: no permission"
        case .notOpened(.noDevice): return "not opened: no suitable device"
        case .notOpened(.refused(let value)): return "not opened: \(status(value))"
        case .requested(let read, let value): return "asked for \(read.name): \(status(value))"
        case .postponed(let read): return "did not ask for \(read.name): keys in use"
        case .battery(let battery, let latency):
            return String(format: "battery after %@: percent %d, flags 0x%02X", ms(latency), battery.percent, battery.flags)
        case .config(let packets, let latency):
            return "config, first packet after \(ms(latency)): packets \(packets.map(String.init).joined(separator: " "))"
        case .bluetoothConfig(let bytes): return "config bytes over Bluetooth: \(bytes.text)"
        case .censusRead(let number, let read): return "census read \(number): \(read.text)"
        case .censusEnded(let report): return "census: \(report.text)"
        case .noReply(let read): return "no reply to \(read.name)"
        case .asleep: return "nothing answered: asleep or out of range"
        case .configAttempt(let number, let packets, let first, let total):
            let list = packets.isEmpty ? "none" : packets.map(String.init).joined(separator: " ")
            return "config attempt \(number): packets \(list), first after \(first.map(ms) ?? "-"), over after \(ms(total))"
        case .block(let block): return "config block: \(block.hex)"
        case .event(let event): return "event: \(event.text)"
        case .writeStarted(let kind): return "write \(kind.rawValue): started"
        case .packetSent(let packet, let send, let value): return "packet \(packet.index), send \(send): \(status(value))"
        case .packetAnswered(let packet, let answer, let latency):
            return "packet \(packet.index): \(what(answer, latency))"
        case .labRead(let experiment, let number): return "\(experiment.rawValue): read R\(number)"
        case .writeEnded(let kind, let verdict): return "write \(kind.rawValue): \(verdict.rawValue)"
        case .bluetoothWriteStarted(let order): return "Bluetooth write \(order.rawValue): started"
        case .bluetoothPacketSent(let packet, let value): return "Bluetooth packet \(packet.index): \(status(value))"
        case .bluetoothPacketAnswered(let packet, let answer, let latency): return "Bluetooth packet \(packet.index): \(what(answer, latency))"
        case .bluetoothRead(let order, let number): return "\(order.rawValue): read \(number)"
        case .bluetoothWriteEnded(let order, let end): return "Bluetooth write \(order.rawValue): \(end?.name ?? "nothing sent")"
        case .bluetoothReviewed: return "Bluetooth lighting: the owner lets it go on"
        }
    }
}

/// A small text file beside the backups. Failing to write it is no reason to stop anything.
public final class WirelessLog: @unchecked Sendable {
    public static let fileName = "wireless.log"
    public static let maxBytes = 256 * 1024

    private let url: URL
    private let maxBytes: Int
    private let lock = NSLock()

    public init(directory: URL, maxBytes: Int = WirelessLog.maxBytes) {
        url = directory.appendingPathComponent(Self.fileName)
        self.maxBytes = maxBytes
    }

    public func append(_ entry: WirelessLogEntry, at date: Date) {
        let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current)
        let line = Data("\(date.formatted(style))  \(entry.text)\n".utf8)
        lock.withLock {
            var kept = (try? Data(contentsOf: url)) ?? Data()
            if kept.count + line.count > maxBytes {
                // The newer half, from the start of a line.
                kept = kept.suffix(maxBytes / 2)
                kept = kept.firstIndex(of: UInt8(ascii: "\n")).map { Data(kept[($0 + 1)...]) } ?? Data()
            }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? (kept + line).write(to: url, options: .atomic)
        }
    }
}
