import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// The Mac, the 2.4G receiver and a keyboard behind it, with a clock that moves only when somebody
/// waits. Frames are read and made here without the code under test.
final class FakeReceiver: WirelessLink, KeyActivity, @unchecked Sendable {
    /// What the keyboard does with the packets of a write.
    enum Firmware: CaseIterable {
        // The packets are gathered in a buffer, and nothing is applied before the last one is in.
        /// As measured on the real keyboard on 2026-12-27: every packet is echoed, a lone one changes
        /// nothing, and ten in a row are applied with packet 9. That a read fills the buffer with the
        /// stored settings, so that a missing packet keeps its value, is a guess and was not measured.
        case measured
        /// The buffer is its own, and holds what was last sent.
        case keepsLastSent
        case zeroedByRead
        case zeroedAfterApply
        /// Packet 0 fills it with a copy of what was last applied, and that copy is empty after power-on.
        case zeroedAtPowerOn
        /// Applied once each of the ten indexes came since the last time.
        case needsAllTen
        /// Applied once ten packets came since the last time, whichever they were.
        case countsToTen
        /// Each packet goes behind the one before it; packet 0 starts again.
        case arrivalOrder
        /// A gap in the indexes empties it, and packet 9 is applied all the same.
        case clearedByAGap

        // Each packet is stored at once, which X2 showed the real keyboard not to do.
        case storesByIndex
        /// Each packet goes behind the one before it; after a pause it starts at 0 again.
        case storesInOrder
        case ignores
        /// By index, but byte 77 is spoiled every time packet 5 comes, and a lone packet 0 spoils it, too.
        case corrupts

        static let gathering: [Firmware] = [
            .measured, .keepsLastSent, .zeroedByRead, .zeroedAfterApply, .zeroedAtPowerOn, .needsAllTen, .countsToTen, .arrivalOrder, .clearedByAGap,
        ]
    }

    enum Echo { case same, none, refusal, commandRefusal, different }

    struct Write: Equatable {
        let frame: [UInt8]
        let at: TimeInterval
    }

    var time: TimeInterval = 1000
    var block = Fixture.real.bytes
    var firmware = Firmware.measured { didSet { if firmware == .zeroedAfterApply { buffer = Self.empty } } }
    /// Where the packets are gathered. Holds the settings at first, as after a write.
    lazy var buffer = block
    /// Changes with every time the receiver is plugged in.
    var connectionID: UInt64? = 1
    var openFailure: WirelessOpenFailure?
    var place = WirelessPresence.receiver
    var permission = WirelessAccess.granted
    var isAsleep = false
    /// By the index and the how manieth time it came.
    var echo: (Int, Int) -> Echo = { _, _ in .same }
    /// Whether packet `index` of the reply to read number `read` (from 1) gets lost.
    var isLost: (_ read: Int, _ index: Int) -> Bool = { _, _ in false }
    var onConfigRead: (Int) -> Void = { _ in }
    var onWrite: (Int) -> Void = { _ in }
    /// Before the keys are looked at.
    var onLook: () -> Void = {}
    var lastKeyAt: TimeInterval = 0
    var isKeyHeld = false

    private(set) var writes: [Write] = []
    private(set) var requests: [(read: WirelessRead, at: TimeInterval)] = []
    private(set) var opened = 0
    private(set) var closed = 0
    private(set) var bluetoothOpened = 0
    var configReads: Int { requests.filter { $0.read == .config }.count }
    var indexes: [Int] { writes.map { Int($0.frame[3]) } }

    private var waiting: [(at: TimeInterval, frame: [UInt8])] = []
    private static let empty = [UInt8](repeating: 0, count: 128)
    private lazy var lastApplied = block
    private var came: [Int] = []
    private var cursor = 0
    private var lastWriteAt: TimeInterval = 0
    private let lock = NSLock()
    private var entries: [WirelessLogEntry] = []
    var log: [WirelessLogEntry] { lock.withLock { entries } }

    func presence() -> WirelessPresence { place }
    func access() -> WirelessAccess { permission }
    func requestAccess() -> Bool { false }
    func secondsSinceLastKeyEvent() -> TimeInterval { onLook(); return isKeyHeld ? 0.01 : time - lastKeyAt }
    func isAnyKeyDown() -> Bool { onLook(); return isKeyHeld }

    func withChannel<T>(_ body: (WirelessChannel) -> T) -> Result<T, WirelessOpenFailure> {
        bluetoothOpened += 1
        return .success(body(BluetoothChannel(world: self)))
    }

    func withReceiver<T>(_ body: (ReceiverChannel) -> T) -> Result<T, WirelessOpenFailure> {
        if let openFailure { return .failure(openFailure) }
        opened += 1
        waiting = []
        defer { closed += 1 }
        return .success(body(Channel(world: self)))
    }

    func withBluetoothWriter<T>(_ body: (BluetoothWriteChannel) -> T) -> Result<T, WirelessOpenFailure> {
        XCTFail("the receiver tests opened the keyboard over Bluetooth for writing")
        return .failure(.noDevice)
    }

    private class BluetoothChannel: WirelessChannel {
        let world: FakeReceiver
        var connectionID: UInt64? { world.connectionID }
        init(world: FakeReceiver) { self.world = world }
        func send(_ read: WirelessRead) -> Int32 { world.answer(read); return 0 }
        func nextReport(within seconds: TimeInterval) -> [UInt8]? { world.next(within: seconds) }
    }

    private final class Channel: BluetoothChannel, ReceiverChannel {
        let capability = ReceiverCapability(vendorID: 0x3554, productID: 0xFA09)!
        func send(_ packet: ReceiverPacket) -> Int32 { world.take(packet.frame); return 0 }
    }

    private func post(_ frame: [UInt8], after seconds: TimeInterval) {
        waiting.append((time + seconds, frame))
        waiting.sort { $0.at < $1.at }
    }

    private func answer(_ read: WirelessRead) {
        requests.append((read, time))
        guard !isAsleep else { return }
        guard read == .config else { return post(WirelessFixture.battery(), after: 0.015) }
        let number = configReads
        onConfigRead(number)
        if firmware == .measured { buffer = block }
        if firmware == .zeroedByRead { buffer = Self.empty }
        for (n, frame) in WirelessFixture.config((0..<10).filter { !isLost(number, $0) }, block).enumerated() { post(frame, after: 0.015 + 0.006 * Double(n)) }
    }

    private func take(_ frame: [UInt8]) {
        writes.append(Write(frame: frame, at: time))
        let index = Int(frame[3])
        let answer = isAsleep ? .none : echo(index, writes.filter { $0.frame[3] == frame[3] }.count)
        onWrite(writes.count)
        guard !isAsleep else { return }
        if answer == .same || answer == .none || answer == .different { store(index, Array(frame[5..<5 + Int(frame[4] & 0x0F)])) }
        func changed(_ change: (inout [UInt8]) -> Void) -> [UInt8] {
            var other = Array(frame.dropLast())
            change(&other)
            return other + [UInt8(other.reduce(0) { $0 + Int($1) } % 256)]
        }
        switch answer {
        case .same: post(frame, after: index == 9 ? 0.027 : 0.008) // as measured, 7 to 14 ms and 27 to 28
        case .none: break
        case .refusal: post(changed { $0[2] |= 0x80 }, after: 0.008)
        case .commandRefusal: post(changed { $0[1] |= 0x80 }, after: 0.008)
        case .different: post(changed { $0[6] ^= 1 }, after: 0.008)
        }
    }

    /// The owner switches it off and on: what is only in memory is gone.
    func powerCycle() {
        came = []
        cursor = 0
        buffer = firmware == .zeroedAfterApply || firmware == .zeroedByRead ? Self.empty : block
        lastApplied = firmware == .zeroedAtPowerOn ? Self.empty : block
    }

    private func gather(_ index: Int, _ payload: [UInt8]) {
        if firmware == .arrivalOrder {
            if index == 0 { cursor = 0 }
        } else { cursor = index * 14 }
        if firmware == .zeroedAtPowerOn, index == 0 { buffer = lastApplied }
        if firmware == .clearedByAGap, index > (came.last ?? -1) + 1 { buffer = Self.empty }
        for (n, byte) in payload.enumerated() where cursor + n < 128 { buffer[cursor + n] = byte }
        cursor += payload.count
        came.append(index)
        switch firmware {
        case .needsAllTen: guard Set(came).count == 10 else { return }
        case .countsToTen: guard came.count == 10 else { return }
        default: guard index == 9 else { return }
        }
        block = buffer
        lastApplied = buffer
        came = []
        if firmware == .zeroedAfterApply { buffer = Self.empty }
        post(WirelessFixture.packet(0x0A, count: 1, index: 0, [7, 0, 0, 0]), after: 0.6)
    }

    private func store(_ index: Int, _ payload: [UInt8]) {
        defer { lastWriteAt = time }
        func put(_ bytes: [UInt8], at offset: Int) { for (n, byte) in bytes.enumerated() where offset + n < 128 { block[offset + n] = byte } }
        switch firmware {
        case .ignores: break
        case .storesByIndex: put(payload, at: index * 14)
        case .corrupts:
            put(payload, at: index * 14)
            if index == 5 || index == 0 { block[77] ^= 0x10 }
        case .measured, .keepsLastSent, .zeroedByRead, .zeroedAfterApply, .zeroedAtPowerOn, .needsAllTen, .countsToTen, .arrivalOrder, .clearedByAGap:
            gather(index, payload)
        case .storesInOrder:
            if time - lastWriteAt > 0.5 { cursor = 0 }
            put(payload, at: cursor)
            cursor += payload.count
        }
    }

    private func next(within seconds: TimeInterval) -> [UInt8]? {
        guard let next = waiting.first, next.at <= time + max(seconds, 0) else {
            time += max(seconds, 0)
            return nil
        }
        waiting.removeFirst()
        time = max(time, next.at)
        return next.frame
    }

    // MARK: The app around it

    func note(_ entry: WirelessLogEntry) { lock.withLock { entries.append(entry) } }
}

/// A support folder with everything a write asks for, and the app's reader on a `FakeReceiver`.
final class ReceiverBench {
    let world = FakeReceiver()
    let folder: TemporaryFolder
    let store: PreferencesStore
    let desk: ReceiverDesk
    let monitor: WirelessMonitor

    /// `change` alters the folder, or the desk, before it is used. Round 2 is closed in the app, and
    /// opened here by the tests of its experiments.
    init(isRound2Open: Bool = false, isOn: Bool = true, hasBackup: Bool = true, isCalibrated: Bool = true, reusing old: TemporaryFolder? = nil, change: (URL) throws -> Void = { _ in }) throws {
        folder = try old ?? TemporaryFolder()
        store = PreferencesStore(directory: folder.url)
        if old == nil {
            if isOn { try store.update { $0.experiments = Experiments(receiverWrites: true) } }
            if hasBackup { try Self.addBackup(in: folder.url) }
            if isCalibrated { try CalibrationStore(url: folder.url.appendingPathComponent("calibration.json")).save(Fixture.calibration()) }
        }
        try change(folder.url)
        desk = ReceiverDesk(directory: folder.url, setting: ExperimentsSetting(store: store))
        monitor = WirelessMonitor(
            link: world, desk: desk, keys: world, log: { [world] entry, _ in world.note(entry) }, hasTimer: false,
            uptime: { [world] in world.time }, date: { [world] in Date(timeIntervalSince1970: world.time) })
        monitor.setVisible(true)
        if isRound2Open { desk.permit = LabPermit(isOpen: true) }
    }

    @discardableResult
    static func addBackup(in folder: URL, _ block: ConfigBlock = Fixture.real([14: 0]).block, at seconds: TimeInterval = 0) throws -> String {
        try Backup.write(
            modelID: 0xA3, config: block, palette: Fixture.realPalette, label: BackupLabel(reason: .manual), root: Backup.root(in: folder),
            date: Fixture.date.addingTimeInterval(seconds)).lastPathComponent
    }

    func tick() { monitor.queue.sync { monitor.tick() } }

    func pass(_ seconds: TimeInterval) {
        let end = world.time + seconds
        while world.time < end {
            tick()
            world.time += 0.5
        }
    }

    private final class Box: @unchecked Sendable { var error: Error?; var count = 0 }

    /// The code of what went wrong, or nil.
    @discardableResult
    func perform(_ job: ReceiverJob) -> String? {
        let box = Box()
        monitor.perform(job) { box.error = $0; box.count += 1 }
        monitor.queue.sync {}
        XCTAssertEqual(box.count, 1, "answered once")
        return box.error.map { BridgeFailure($0).code }
    }

    /// The lines of `wireless-writes.jsonl`.
    func journal() throws -> [[String: Any]] {
        let url = folder.url.appendingPathComponent("wireless-writes.jsonl")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
    }

    /// `kind phase verdict`, line by line.
    func story() throws -> [String] {
        try journal().map { [$0["kind"], $0["phase"], $0["verdict"]].compactMap { $0 as? String }.joined(separator: " ") }
    }
}
