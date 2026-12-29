import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// The Mac and a keyboard that is on Bluetooth or on the 2.4G receiver, with a clock that moves only
/// when somebody waits. Nobody has seen the real keyboard take a write over Bluetooth, so each way it
/// may go is a model of its own. Frames are read and made here without the code under test.
final class FakeBluetooth: WirelessLink, KeyActivity, @unchecked Sendable {
    enum Firmware: CaseIterable {
        /// The packets are gathered by their index, and applied with packet 9, as over the receiver.
        case appliesAtTheLast
        /// Each is stored at once.
        case storesAtOnce
        /// They are echoed and nothing else.
        case ignores
        /// As the first, but a byte in packet 5 is spoiled.
        case spoils
        /// The same with a byte in packet 7, which never comes in over Bluetooth.
        case spoilsUnseen
        /// It says nothing any more once packet 9 was applied.
        case fallsSilent
        /// It applies with packet 9, and goes back to the old settings some reads later.
        case goesBack
    }

    enum Echo: CaseIterable {
        case same
        /// The packet came through and the answer did not.
        case none
        /// The packet itself was lost.
        case lost
        case refusal, commandRefusal, different
        /// From this packet on nothing is said or taken.
        case silence
    }

    struct Write: Equatable {
        let frame: [UInt8]
        let at: TimeInterval
    }

    var time: TimeInterval = 1000
    var percent: UInt8 = 100
    /// What the clock on the wall is ahead of `time`: that one stands still while the Mac sleeps.
    var slept: TimeInterval = 0
    /// The settings; the byte that tells the link is put in with each answer.
    var block = Fixture.real.bytes
    var firmware = Firmware.appliesAtTheLast
    var place = WirelessPresence.receiver
    var permission = WirelessAccess.granted
    var openFailure: WirelessOpenFailure?
    var connectionID: UInt64? = 7
    var keyboard: String? = "one"
    /// The connection is gone once this packet was confirmed.
    var dropsAfter: Int?
    var bluetoothFlag: UInt8 = 2
    var lastKeyAt: TimeInterval = 0
    var isKeyHeld = false
    var isSilent = false
    var echo: (Int) -> Echo = { _ in .same }
    /// What macOS says to the sending of a packet, by its index. After anything but 0 it never left the Mac.
    var sendStatus: (Int) -> Int32 = { _ in 0 }
    /// A byte that is spoiled as well when the packets are applied.
    var spoiled: Int?
    var echoDelay: TimeInterval = 0.03
    /// Every packet comes over Bluetooth, too.
    var deliversAll = false
    /// What a read over Bluetooth brings, by its number from 1 on.
    lazy var arrives: (Int) -> [Int] = { [unowned self] in deliversAll ? Array(0..<10) : Self.measured[($0 - 1) % Self.measured.count] }
    var onConfigRead: (Int) -> Void = { _ in }
    var onWrite: (Int) -> Void = { _ in }

    /// The groups the real keyboard answered with on 2026-12-27, the rare ones more often than there.
    private static let measured = [[0, 1, 5, 9], [0, 1, 5, 8], [0, 1, 2, 5, 6, 9], [0, 1, 4, 9], [0, 1, 5, 8, 9]]

    /// The two groups that were by far the commonest there, in turn: packets 2, 4 and 6 stay out.
    static func common(_ read: Int) -> [Int] { read % 2 == 0 ? [0, 1, 5, 9] : [0, 1, 5, 8] }

    private(set) var writes: [Write] = []
    private(set) var requests: [(read: WirelessRead, at: TimeInterval)] = []
    private(set) var writerOpened = 0
    private(set) var echoedAt: [TimeInterval] = []
    var bluetoothReads = 0
    var indexes: [Int] { writes.map { Int($0.frame[3]) } }

    private var waiting: [(at: TimeInterval, frame: [UInt8])] = []
    private lazy var buffer = block
    private var old: [UInt8]?
    private var readsSinceApplied = 0
    private let lock = NSLock()
    private var entries: [WirelessLogEntry] = []
    var log: [WirelessLogEntry] { lock.withLock { entries } }
    var onNote: (WirelessLogEntry) -> Void = { _ in }
    func note(_ entry: WirelessLogEntry) {
        lock.withLock { entries.append(entry) }
        onNote(entry)
    }

    func presence() -> WirelessPresence { place }
    func access() -> WirelessAccess { permission }
    func requestAccess() -> Bool { false }
    func secondsSinceLastKeyEvent() -> TimeInterval { isKeyHeld ? 0 : time - lastKeyAt }
    func isAnyKeyDown() -> Bool { isKeyHeld }

    func withChannel<T>(_ body: (WirelessChannel) -> T) -> Result<T, WirelessOpenFailure> { open(.bluetooth) { body(Channel(self)) } }
    func withReceiver<T>(_ body: (ReceiverChannel) -> T) -> Result<T, WirelessOpenFailure> { open(.receiver) { body(Receiver(self)) } }
    func withBluetoothWriter<T>(_ body: (BluetoothWriteChannel) -> T) -> Result<T, WirelessOpenFailure> {
        writerOpened += 1
        return open(.bluetooth) { body(Writer(self)) }
    }

    private func open<T>(_ link: WirelessPresence, _ body: () -> T) -> Result<T, WirelessOpenFailure> {
        if let openFailure { return .failure(openFailure) }
        guard place == link else { return .failure(.noDevice) }
        waiting = []
        return .success(body())
    }

    private class Channel: WirelessChannel {
        let world: FakeBluetooth
        init(_ world: FakeBluetooth) { self.world = world }
        var connectionID: UInt64? { world.connectionID }
        func send(_ read: WirelessRead) -> Int32 { world.answer(read); return 0 }
        func nextReport(within seconds: TimeInterval) -> [UInt8]? { world.next(within: seconds) }
    }

    private final class Receiver: Channel, ReceiverChannel {
        let capability = ReceiverCapability(vendorID: 0x3554, productID: 0xFA09)!
        func send(_ packet: ReceiverPacket) -> Int32 { XCTFail("a write over the receiver"); return 0 }
    }

    private final class Writer: Channel, BluetoothWriteChannel {
        let capability = BluetoothCapability(vendorID: 0x3554, productID: 0xFA07)!
        var keyboard: String? { world.keyboard }
        func send(_ packet: BluetoothPacket) -> Int32 { world.take(packet.frame) }
    }

    func post(_ frame: [UInt8], after seconds: TimeInterval) {
        waiting.append((time + seconds, frame))
        waiting.sort { $0.at < $1.at }
    }

    /// The settings as they are read over the link in use.
    var shown: [UInt8] {
        var bytes = block
        bytes[14] = place == .bluetooth ? bluetoothFlag : 1
        return bytes
    }

    private func answer(_ read: WirelessRead) {
        requests.append((read, time))
        guard !isSilent else { return }
        guard read == .config else { return post(WirelessFixture.battery(percent), after: 0.015) }
        var packets = Array(0..<10)
        if place == .bluetooth {
            bluetoothReads += 1
            onConfigRead(bluetoothReads)
            packets = arrives(bluetoothReads)
            readsSinceApplied += 1
            if firmware == .goesBack, readsSinceApplied > 3, let old { block = old }
        }
        for (n, frame) in WirelessFixture.config(packets, shown).enumerated() { post(frame, after: 0.015 + 0.006 * Double(n)) }
    }

    private func take(_ frame: [UInt8]) -> Int32 {
        writes.append(Write(frame: frame, at: time))
        let index = Int(frame[3])
        guard sendStatus(index) == 0 else { return sendStatus(index) }
        let answer = isSilent ? .silence : echo(index)
        onWrite(writes.count)
        func changed(_ change: (inout [UInt8]) -> Void) -> [UInt8] {
            var other = Array(frame.dropLast())
            change(&other)
            return other + [UInt8(other.reduce(0) { $0 + Int($1) } % 256)]
        }
        switch answer {
        case .same, .none, .different: store(index, Array(frame[5..<5 + Int(frame[4])]))
        case .silence: isSilent = true
        case .lost, .refusal, .commandRefusal: break
        }
        let reply: [UInt8]?
        switch answer {
        case .same: reply = frame
        case .refusal: reply = changed { $0[2] |= 0x80 }
        case .commandRefusal: reply = changed { $0[1] |= 0x80 }
        case .different: reply = changed { $0[6] ^= 1 }
        case .none, .lost, .silence: reply = nil
        }
        guard let reply else { return 0 }
        post(reply, after: echoDelay)
        echoedAt.append(time + echoDelay)
        if index == dropsAfter { isSilent = true }
        return 0
    }

    private func store(_ index: Int, _ payload: [UInt8]) {
        guard firmware != .ignores else { return }
        if index == 0 { buffer = block }
        buffer.replaceSubrange(index * 14..<index * 14 + payload.count, with: payload)
        if firmware == .storesAtOnce { block = buffer }
        guard index == 9 else { return }
        old = block
        block = buffer
        readsSinceApplied = 0
        if firmware == .spoils { block[77] ^= 0x10 }
        if firmware == .spoilsUnseen { block[100] ^= 0x10 }
        if let spoiled { block[spoiled] ^= 0x10 }
        if firmware == .fallsSilent { return isSilent = true }
        post(WirelessFixture.packet(0x0A, count: 1, index: 0, [7, 0, 0, 0]), after: 0.9)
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
}

/// A support folder with everything a write asks for, and the app's reader on a `FakeBluetooth`.
final class BluetoothBench {
    let world = FakeBluetooth()
    let folder: TemporaryFolder
    let store: PreferencesStore
    let desk: ReceiverDesk
    let monitor: WirelessMonitor

    init(isOn: Bool = true, isLightingOn: Bool = false, hasBackup: Bool = true, reusing old: TemporaryFolder? = nil) throws {
        folder = try old ?? TemporaryFolder()
        store = PreferencesStore(directory: folder.url)
        if old == nil {
            try store.update { $0.experiments = Experiments(receiverWrites: true, bluetoothWrites: isOn, bluetoothLighting: isLightingOn, showLab: isOn) }
            if hasBackup { try ReceiverBench.addBackup(in: folder.url) }
            try CalibrationStore(url: folder.url.appendingPathComponent("calibration.json")).save(Fixture.calibration())
        }
        desk = ReceiverDesk(directory: folder.url, setting: ExperimentsSetting(store: store))
        monitor = WirelessMonitor(
            link: world, desk: desk, keys: world, log: { [world] entry, _ in world.note(entry) }, hasTimer: false,
            uptime: { [world] in world.time }, date: { [world] in Date(timeIntervalSince1970: world.time + world.slept) })
        monitor.setVisible(true)
    }

    func pass(_ seconds: TimeInterval) {
        let end = world.time + seconds
        while world.time < end {
            monitor.queue.sync { monitor.tick() }
            world.time += 0.5
        }
    }

    func switchTo(_ place: WirelessPresence) {
        world.place = .absent
        pass(1)
        world.place = place
        pass(8)
    }

    func census() throws {
        try monitor.startCensus()
        monitor.queue.sync {}
    }

    /// A whole read over the receiver, and forty over Bluetooth.
    func gather() throws {
        switchTo(.receiver)
        switchTo(.bluetooth)
        try census()
    }

    var state: BluetoothStateReply { monitor.labState().bluetooth }
    var problems: [String] { state.problems.map { ([$0.kind.rawValue] + $0.packets.map(String.init)).joined(separator: " ") } }

    private final class Box: @unchecked Sendable { var error: Error?; var count = 0 }

    /// The code of what went wrong, or nil. `shown`: the block the page showed.
    @discardableResult
    func run(_ experiment: BluetoothExperiment, shown: String? = nil) -> String? {
        let box = Box()
        monitor.runOverBluetooth(experiment, shown: shown ?? state.steps.first { $0.id == experiment }?.block ?? "") { box.error = $0; box.count += 1 }
        monitor.queue.sync {}
        XCTAssertEqual(box.count, 1, "answered once")
        return box.error.map { BridgeFailure($0).code }
    }

    /// Changes the lighting as the page does; the code of what went wrong, or nil.
    @discardableResult
    func light(_ change: ReceiverEditing.Lighting) -> String? {
        let box = Box()
        monitor.lightOverBluetooth(change) { box.error = $0; box.count += 1 }
        monitor.queue.sync {}
        XCTAssertEqual(box.count, 1, "answered once")
        if box.error is BluetoothLightingUnchanged { return "unchanged" }
        return box.error.map { BridgeFailure($0).code }
    }

    var lighting: BluetoothLightingReply { monitor.snapshot().bluetoothLighting }
    var known: BluetoothKnown? { BluetoothKnownStore(directory: folder.url).load() }

    /// Nothing new can be saved in the folder from now on, and what is there can be read and removed: as
    /// on a full disk.
    func refuseNewFiles() throws { try chmod("+a") }
    func allowNewFiles() throws { try chmod("-a") }

    private func chmod(_ change: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/chmod")
        process.arguments = [change, "everyone deny add_file,add_subdirectory", folder.url.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let probe = folder.url.appendingPathComponent("probe")
        XCTAssertEqual((try? Data().write(to: probe, options: .atomic)) == nil, change == "+a", "control")
        try? FileManager.default.removeItem(at: probe)
    }

    func damageTheStore(_ name: String = "bluetooth-write.json") throws {
        let url = folder.url.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("a"), withIntermediateDirectories: true)
    }

    func last(_ experiment: BluetoothExperiment) -> BluetoothRun? { state.steps.first { $0.id == experiment }?.last }

    func journal() throws -> [[String: Any]] {
        let url = folder.url.appendingPathComponent("wireless-writes.jsonl")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
    }
}
