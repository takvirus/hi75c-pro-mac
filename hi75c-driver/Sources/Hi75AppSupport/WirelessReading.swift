import Foundation
import Hi75Core

/// The reply to the battery request.
public struct WirelessBattery: Equatable, Sendable {
    public let percent: UInt8
    public let flags: UInt8

    /// By other projects, not measured on this keyboard. The percentage may then be 0 whatever the
    /// battery holds.
    public var isOnUSBPower: Bool { flags & 0x10 != 0 }

    init?(_ frame: [UInt8]) {
        guard let packet = WirelessPacket(frame, replyTo: .battery), packet.count == 1, packet.index == 0,
            packet.payload.count == WirelessRead.battery.payloadLength
        else { return nil }
        percent = packet.payload[0]
        flags = packet.payload[1]
    }
}

/// The part of the config that arrived in one read, for showing it. Over Bluetooth most of a reply
/// is lost.
///
/// SAFETY: writing a config put together from pieces is how a keyboard of this family was broken
/// (research/wireless-write-study.md, section 12). So the bytes stay in here: what comes out are
/// single settings to show, and there is no way to a block. `SafetyTests` goes red if one appears.
public struct PartialWirelessConfig: Equatable, Sendable {
    public struct Slot: Equatable, Sendable {
        public let brightness: Int
        public let speed: Int
        public let color: Int
    }

    /// Compared with those of Hi75Core by a test.
    enum Offset {
        static let debounce = 3
        static let gameFlag = 9
        static let effectID = 10
        static let sleepTimer = 24
        static let knobMode = 26
        static let osMode = 27
        static let effectsWithSlot = 1...18
        static func slot(of effect: Int) -> Int { SlotHypothesis.a.rawValue + 2 * (effect - 1) }
    }

    static let packetCount = 10

    private var parts: [Int: [UInt8]] = [:]
    private var contradicted: Set<Int> = []

    init() {}

    /// From a whole read over the 2.4G receiver.
    init(_ block: ReceiverBlock) {
        for index in 0..<Self.packetCount { parts[index] = Array(block.bytes[ReceiverTarget.range(ofPacket: index)]) }
    }

    /// From a block that is known.
    init(_ known: BluetoothKnown) {
        for index in 0..<Self.packetCount { parts[index] = Array(known.bytes[ReceiverTarget.range(ofPacket: index)]) }
    }

    /// Takes in one frame; false if it is not a sane packet of a config reply.
    mutating func add(_ frame: [UInt8]) -> Bool {
        guard let packet = WirelessPacket(frame, replyTo: .config), packet.count == Self.packetCount, packet.index < Self.packetCount,
            packet.payload.count == min(WirelessFrame.maxPayload, WirelessRead.config.payloadLength - packet.index * WirelessFrame.maxPayload)
        else { return false }
        // Two different versions of one packet: neither is shown.
        if let known = parts[packet.index], known != packet.payload { contradicted.insert(packet.index) }
        parts[packet.index] = contradicted.contains(packet.index) ? nil : packet.payload
        return true
    }

    /// The numbers of the packets that arrived.
    public var packets: [Int] { parts.keys.sorted() }
    /// What arrived, for the log and nothing else: to compare it later with what the receiver reads.
    var bytesForTheLog: LoggedBytes { LoggedBytes(parts) }

    /// Text from the start, so that no byte comes back out of it.
    public struct LoggedBytes: Equatable, Sendable {
        let text: String

        fileprivate init(_ parts: [Int: [UInt8]]) {
            text = parts.sorted { $0.key < $1.key }.map { "\($0.key) [\(Hex.string($0.value))]" }.joined(separator: ", ")
        }
    }

    /// Whether any of the settings outside the slots arrived; without them there is nothing to show.
    var holdsSettings: Bool { effectID != nil || osMode != nil }

    private func byte(_ offset: Int) -> Int? {
        parts[offset / WirelessFrame.maxPayload].map { Int($0[offset % WirelessFrame.maxPayload]) }
    }

    public var debounce: Int? { byte(Offset.debounce) }
    public var gameFlag: Int? { byte(Offset.gameFlag) }
    public var effectID: Int? { byte(Offset.effectID) }
    public var sleepTimer: Int? { byte(Offset.sleepTimer) }
    public var knobMode: Int? { byte(Offset.knobMode) }
    public var osMode: Int? { byte(Offset.osMode) }

    /// What the current effect is set to, if its two bytes arrived as well.
    public var currentSlot: Slot? {
        guard let effectID, Offset.effectsWithSlot.contains(effectID) else { return nil }
        let offset = Offset.slot(of: effectID)
        guard let brightness = byte(offset), let packed = byte(offset + 1) else { return nil }
        return Slot(brightness: brightness, speed: packed >> 4, color: packed & 0x0F)
    }
}

/// An open keyboard, for the length of one job. With this alone it can only be read.
public protocol WirelessChannel: AnyObject {
    /// Tells one connection from the next: another one each time the receiver is plugged in, or the
    /// keyboard comes back over Bluetooth. See `ReceiverConnection` and `BluetoothGathering`.
    var connectionID: UInt64? { get }
    /// Sends one of the two requests. Returns what the system answered; 0 is success.
    func send(_ read: WirelessRead) -> Int32
    /// The next report that passed `VendorReportFilter`, or nil when none came in time.
    func nextReport(within seconds: TimeInterval) -> [UInt8]?
}

/// The open keyboard over Bluetooth, for what `BluetoothOrder` lists and nothing else.
public protocol BluetoothWriteChannel: WirelessChannel {
    var capability: BluetoothCapability { get }
    /// Which keyboard it is, as the system states it; nil if it does not. Read from the registry.
    var keyboard: String? { get }
    /// Sends one packet of a config write. Returns what the system answered; 0 is success.
    func send(_ packet: BluetoothPacket) -> Int32
}

/// The open 2.4G receiver.
public protocol ReceiverChannel: WirelessChannel {
    var capability: ReceiverCapability { get }
    /// Sends one packet of a config write. Returns what the system answered; 0 is success.
    func send(_ packet: ReceiverPacket) -> Int32
}

/// One read: the battery, a pause, the config.
struct WirelessReading {
    /// The keyboard answers in about 15 ms, and a burst lasts about 60 ms.
    enum Timing {
        static let battery: TimeInterval = 1
        static let pause: TimeInterval = 0.5
        static let configFirst: TimeInterval = 1.5
        static let configNext: TimeInterval = 0.25
        static let configTotal: TimeInterval = 2
    }

    var battery: WirelessBattery?
    var config: PartialWirelessConfig?
    /// Over the receiver only: how the read went, and with it the block, if it is whole.
    var receiver: ReceiverRead?
    /// Over Bluetooth only: what the request brought, to hold against what is known.
    var bluetooth: BluetoothConfig?
    /// The requests that were sent. Fewer than two when a key was pressed meanwhile.
    var requested: [WirelessRead] = []

    var isAnswered: Bool { battery != nil || config != nil }

    /// `isQuiet` is asked before each request: one sent while a key is held can reportedly lose
    /// the release of that key. `connection`: over the receiver, where a whole read is remembered; nil
    /// over Bluetooth. `isBatteryOnly`: the first of the two requests, and not the second.
    static func take(
        from channel: WirelessChannel, over connection: ReceiverConnection?, rest: WirelessRest, isBatteryOnly: Bool = false, log: (WirelessLogEntry) -> Void
    ) -> WirelessReading {
        let now = rest.now
        var reading = WirelessReading()
        func next(within seconds: TimeInterval) -> [UInt8]? {
            let frame = channel.nextReport(within: seconds)
            if let event = frame.flatMap(WirelessEvent.init) { log(.event(event)) }
            return frame
        }
        func ask(for read: WirelessRead) -> TimeInterval? {
            let sentAt = Self.ask(channel, for: read, rest: rest, log: log)
            if sentAt != nil { reading.requested.append(read) }
            return sentAt
        }

        guard let batteryAt = ask(for: .battery) else { return reading }
        func takeBattery(_ frame: [UInt8]) {
            guard reading.battery == nil, let battery = WirelessBattery(frame) else { return }
            reading.battery = battery
            log(.battery(battery, latency: now() - batteryAt))
        }
        while reading.battery == nil, let frame = next(within: batteryAt + Timing.battery - now()) { takeBattery(frame) }
        if reading.battery == nil { log(.noReply(.battery)) }
        let resumeAt = now() + Timing.pause
        // A reply that is late still counts.
        while let frame = next(within: resumeAt - now()) { takeBattery(frame) }
        if isBatteryOnly { return reading }

        if let connection {
            let read = ReceiverRead.take(from: channel, over: connection, rest: rest, next: next, log: log)
            reading.receiver = read
            if read.gap != .keysInUse { reading.requested.append(.config) }
            if read.attempts.contains(where: { !$0.isEmpty }) { reading.config = read.partial }
            if read.gap == .nothing { log(.noReply(.config)) }
            return reading
        }

        guard let read = takeBluetoothConfig(from: channel, rest: rest, next: next, log: log) else { return reading }
        reading.requested.append(.config)
        reading.bluetooth = read
        if !read.config.packets.isEmpty { reading.config = read.config }
        return reading
    }

    /// What one request for the config brings over Bluetooth.
    struct BluetoothConfig {
        let sentAt: TimeInterval
        var config = PartialWirelessConfig()
        /// Every sound packet of the reply, in the order they came.
        var packets: [(packet: WirelessPacket, at: TimeInterval)] = []
    }

    /// One request and its reply. Nil if keys are in use, and nothing was sent.
    static func takeBluetoothConfig(
        from channel: WirelessChannel, rest: WirelessRest, next: (TimeInterval) -> [UInt8]?, log: (WirelessLogEntry) -> Void
    ) -> BluetoothConfig? {
        guard let sentAt = ask(channel, for: .config, rest: rest, log: log) else { return nil }
        var read = BluetoothConfig(sentAt: sentAt)
        var end = sentAt + Timing.configFirst
        while let frame = next(end - rest.now()) {
            guard read.config.add(frame), let packet = WirelessPacket(frame) else { continue }
            read.packets.append((packet, rest.now()))
            end = min(rest.now() + Timing.configNext, sentAt + Timing.configTotal)
        }
        if let first = read.packets.first, !read.config.packets.isEmpty {
            log(.config(packets: read.config.packets, latency: first.at - sentAt))
            log(.bluetoothConfig(read.config.bytesForTheLog))
        } else {
            log(.noReply(.config))
        }
        return read
    }

    /// Sends a request, and says when; nil if keys are in use.
    private static func ask(_ channel: WirelessChannel, for read: WirelessRead, rest: WirelessRest, log: (WirelessLogEntry) -> Void) -> TimeInterval? {
        guard rest.isQuiet() else {
            log(.postponed(read))
            return nil
        }
        let sentAt = rest.now()
        log(.requested(read, status: channel.send(read)))
        return sentAt
    }
}
