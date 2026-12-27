import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// A keyboard over Bluetooth that answers with some of the ten packets, as told.
private final class LossyKeyboard: WirelessLink, KeyActivity, @unchecked Sendable {
    var time: TimeInterval = 1000
    var place = WirelessPresence.bluetooth
    var permission = WirelessAccess.granted
    var openFailure: WirelessOpenFailure?
    var lastKeyAt: TimeInterval = 0
    var isKeyHeld = false
    /// The packets of each reply, by the number of the read from 1 on.
    var arrives: (Int) -> [Int] = { _ in [0, 1, 5, 9] }
    var block = Fixture.real([14: 0]).bytes
    var onRequest: (Int) -> Void = { _ in }
    var onListen: () -> Void = {}
    private(set) var sent: [(read: WirelessRead, at: TimeInterval)] = []
    private(set) var closed = 0
    var configReads: [TimeInterval] { sent.filter { $0.read == .config }.map(\.at) }

    func presence() -> WirelessPresence { place }
    func access() -> WirelessAccess { permission }
    func requestAccess() -> Bool { false }
    func secondsSinceLastKeyEvent() -> TimeInterval { isKeyHeld ? 0 : time - lastKeyAt }
    func isAnyKeyDown() -> Bool { isKeyHeld }

    func withChannel<T>(_ body: (WirelessChannel) -> T) -> Result<T, WirelessOpenFailure> {
        if let openFailure { return .failure(openFailure) }
        defer { closed += 1 }
        return .success(body(Channel(keyboard: self)))
    }

    func withReceiver<T>(_ body: (ReceiverChannel) -> T) -> Result<T, WirelessOpenFailure> {
        XCTFail("the census opened the receiver")
        return .failure(.noDevice)
    }

    func withBluetoothWriter<T>(_ body: (BluetoothWriteChannel) -> T) -> Result<T, WirelessOpenFailure> {
        XCTFail("the census opened the keyboard for writing")
        return .failure(.noDevice)
    }

    private final class Channel: WirelessChannel {
        let connectionID: UInt64? = 1
        private let keyboard: LossyKeyboard
        private var waiting: [(at: TimeInterval, frame: [UInt8])] = []
        init(keyboard: LossyKeyboard) { self.keyboard = keyboard }

        func send(_ read: WirelessRead) -> Int32 {
            keyboard.sent.append((read, keyboard.time))
            guard read == .config else {
                waiting.append((keyboard.time + 0.015, WirelessFixture.battery()))
                return 0
            }
            let number = keyboard.configReads.count
            keyboard.onRequest(number)
            waiting += WirelessFixture.config(keyboard.arrives(number), keyboard.block).enumerated().map { (keyboard.time + 0.02 * Double($0 + 1), $1) }
            return 0
        }

        func nextReport(within seconds: TimeInterval) -> [UInt8]? {
            keyboard.onListen()
            guard seconds > 0 else { return nil }
            guard let next = waiting.first, next.at <= keyboard.time + seconds else {
                keyboard.time += seconds
                return nil
            }
            waiting.removeFirst()
            keyboard.time = max(keyboard.time, next.at)
            return next.frame
        }
    }
}

final class CensusTests: XCTestCase {
    private var folder: TemporaryFolder!
    private let world = LossyKeyboard()
    private var log: [String] = []
    private var chance = 0.0
    /// Rotates so that every packet comes, as measured: four or five of ten.
    private let sets = [[0, 1, 5, 9], [0, 1, 5, 8], [0, 1, 2, 5, 6, 9], [0, 3, 4, 7]]

    override func setUpWithError() throws { folder = try TemporaryFolder() }

    private func monitor() -> WirelessMonitor {
        let setting = ExperimentsSetting(store: nil)
        let monitor = WirelessMonitor(
            link: world, desk: ReceiverDesk(directory: folder.url, setting: setting), keys: world, log: { [unowned self] entry, _ in log.append(entry.text) },
            hasTimer: false, uptime: { [world] in world.time }, date: { [world] in Date(timeIntervalSince1970: world.time) }, chance: { [unowned self] in chance })
        monitor.setVisible(true)
        monitor.queue.sync { monitor.tick() }
        world.time += 5
        return monitor
    }

    /// One whole census, and its report.
    private func census(_ monitor: WirelessMonitor? = nil) throws -> CensusReport {
        let monitor = monitor ?? self.monitor()
        try monitor.startCensus()
        monitor.queue.sync {}
        let state = monitor.labState().census
        XCTAssertNil(state.running)
        return try XCTUnwrap(state.last)
    }

    private func keepReceiverBlock(_ bytes: [UInt8], at seconds: TimeInterval) throws {
        let text = #"{"block":"\#(ReceiverBlock.hex(bytes))","readAt":"\#(Date(timeIntervalSince1970: seconds).ISO8601Format())"}"#
        try Data(text.utf8).write(to: folder.url.appendingPathComponent("receiver-block.json"))
    }

    // MARK: What it counts

    func testAWholeBlockIsGatheredAndComparedWithTheReceivers() throws {
        world.arrives = { [sets] in sets[($0 - 1) % 4] }
        try keepReceiverBlock(Fixture.real([14: 1]).bytes, at: 400)
        let monitor = monitor()
        let before = world.sent.count
        let report = try census(monitor)
        XCTAssertEqual(world.sent.dropFirst(before).map(\.read), Array(repeating: .config, count: 40), "and no other request")
        XCTAssertEqual(report.end, .finished)
        XCTAssertEqual([report.reads.count, report.wanted], [40, 40])
        let shift = before - 1 // the reader's own read took a turn, too
        let sent = (0..<40).map { sets[($0 + shift) % 4] }
        XCTAssertEqual(report.reads.map { $0.packets.map(\.index) }, sent)
        XCTAssertEqual(report.reads[0].packets.map(\.ms), sent[0].indices.map { 20 * ($0 + 1) })
        XCTAssertEqual(report.indexes.map(\.index), Array(0..<10))
        XCTAssertEqual(report.indexes.map(\.seen), [40, 30, 10, 10, 10, 30, 10, 10, 10, 20])
        XCTAssertTrue(report.indexes.allSatisfy(\.isSteady))
        XCTAssertEqual(report.indexes.map(\.payloads), (0..<10).map { [ReceiverBlock.hex(Array(world.block[$0 * 14..<min($0 * 14 + 14, 128)]))] })
        XCTAssertEqual(Set(report.groups.map(\.packets)), Set(sets))
        XCTAssertEqual(report.groups.map(\.count), [10, 10, 10, 10])
        XCTAssertTrue(report.isWhole)
        let receiver = try XCTUnwrap(report.receiver)
        XCTAssertEqual(receiver.changes, [.init(offset: 14, before: 1, after: 0)], "the link flag")
        XCTAssertEqual(receiver.packets, Array(0..<10))
        XCTAssertEqual(receiver.ageSeconds, Int(world.time) - 400)
        XCTAssertEqual(world.closed, 2)

        // The log has a line for each read and one in the end; the file is that of the newest, and read again.
        XCTAssertEqual(log.count { $0.hasPrefix("census read ") }, 40)
        XCTAssertTrue(log.contains("census read 1: packets " + sent[0].enumerated().map { "\($1) after \(20 * ($0 + 1)) ms" }.joined(separator: ", ")))
        let last = try XCTUnwrap(log.last)
        for part in ["census: finished, 40 of 40 reads", "0:40", "7:10", "{0 3 4 7} x10", "a whole block", "offsets 14 differ"] { XCTAssertTrue(last.contains(part), last) }
        XCTAssertEqual(log.count { $0.hasPrefix("config bytes over Bluetooth: ") }, 41)
        let file = try Data(contentsOf: folder.url.appendingPathComponent("bluetooth-census.json"))
        XCTAssertEqual(try JSONDecoder().decode(CensusReport.self, from: file), report)
        XCTAssertEqual(self.monitor().labState().census.last, report)
        world.arrives = { _ in [0] }
        let next = try census()
        XCTAssertEqual(next.indexes.map(\.seen), [40] + [Int](repeating: 0, count: 9))
        XCTAssertEqual(try JSONDecoder().decode(CensusReport.self, from: Data(contentsOf: folder.url.appendingPathComponent("bluetooth-census.json"))), next)
    }

    /// Every index twice and always the same, or the block is not whole. The first row is the control.
    func testWhenABlockIsWhole() throws {
        let all = Array(0..<10)
        let payload: (Int) -> [UInt8] = { [world] in Array(world.block[$0 * 14..<min($0 * 14 + 14, 128)]) }
        func report(_ reads: [[Int]], _ change: (inout [[CensusReport.Sighting]]) -> Void = { _ in }) -> CensusReport {
            var sightings = reads.map { $0.map { CensusReport.Sighting(index: $0, ms: 1, payload: payload($0)) } }
            change(&sightings)
            return CensusReport(sightings, end: .finished, at: Date(), receiver: .init(bytes: Fixture.real.bytes, readAt: Date()))
        }
        XCTAssertTrue(report([all, all]).isWhole)
        XCTAssertFalse(report([all]).isWhole)
        for index in all {
            let others = all.filter { $0 != index }
            XCTAssertFalse(report([all, others]).isWhole, "\(index) once")
            XCTAssertFalse(report([others, others]).isWhole, "\(index) never")
            XCTAssertFalse(report([others + [index, index], others]).isWhole, "\(index) twice in one reply counts once")
            let unsteady = report([all, all]) { $0[1][index] = .init(index: index, ms: 1, payload: payload(index).map { $0 ^ 1 }) }
            XCTAssertFalse(unsteady.isWhole, "\(index) not steady")
            XCTAssertEqual(unsteady.indexes.map(\.isSteady), all.map { $0 != index })
            XCTAssertEqual(unsteady.indexes[index].payloads.count, 2)
            XCTAssertEqual(unsteady.receiver?.packets, others, "and is not compared")
        }
        let badEnd = report([all, all]) { for read in 0..<2 { $0[read][9] = .init(index: 9, ms: 1, payload: [0x5A, 0xA6]) } }
        XCTAssertTrue(badEnd.indexes[9].isSteady)
        XCTAssertFalse(badEnd.isWhole, "steady, and not the end of a block")
        XCTAssertEqual(badEnd.receiver?.changes.map(\.offset), [14, 127].filter { world.block[$0] != Fixture.real[$0] || $0 == 127 })
        XCTAssertFalse(report([]).isWhole)
        XCTAssertEqual(report([[0, 1], [1], [0, 1], [], []]).groups, [.init(packets: [], count: 2), .init(packets: [0, 1], count: 2), .init(packets: [1], count: 1)])
    }

    func testWithoutAReceiverBlockItSaysSo() throws {
        XCTAssertNil(try census().receiver)
        XCTAssertTrue(try XCTUnwrap(log.last).hasSuffix("no receiver block to compare with"))
        for text in ["", "{}", #"{"block":"00","readAt":"2026-12-27T00:00:00Z"}"#, #"{"block":"\#(String(repeating: "00", count: 128))","readAt":"2026-12-27T00:00:00Z"}"#] {
            try Data(text.utf8).write(to: folder.url.appendingPathComponent("receiver-block.json"))
            XCTAssertNil(CensusStore(directory: folder.url).knownBlock(), text)
        }
        try keepReceiverBlock(Fixture.real.bytes, at: 5)
        XCTAssertEqual(CensusStore(directory: folder.url).knownBlock(), .init(bytes: Fixture.real.bytes, readAt: Date(timeIntervalSince1970: 5)), "control")
    }

    /// Every whole read over the receiver is kept, and nothing less.
    func testTheReceiverBlockIsKept() throws {
        let bench = try ReceiverBench()
        let store = CensusStore(directory: bench.folder.url)
        bench.world.isLost = { $1 == 4 }
        bench.tick()
        XCTAssertGreaterThan(bench.world.configReads, 0, "control")
        XCTAssertNil(store.knownBlock())
        bench.world.isLost = { _, _ in false }
        bench.world.lastKeyAt = bench.world.time
        bench.pass(12)
        XCTAssertEqual(store.knownBlock()?.bytes, Fixture.real.bytes)
        let first = try XCTUnwrap(store.knownBlock()?.readAt)
        XCTAssertNil(bench.perform(.lighting(.init(effectId: 1))))
        XCTAssertEqual(store.knownBlock()?.bytes, Fixture.real([10: 1]).bytes, "the newest")
        XCTAssertGreaterThan(try XCTUnwrap(store.knownBlock()?.readAt), first)
    }

    // MARK: When it reads

    func testTheReadsKeepApart() throws {
        for (value, extra) in [(0, 0), (0.5, 0.15), (1, 0.3), (-3, 0), (7, 0.3)] as [(Double, TimeInterval)] {
            chance = value
            let monitor = monitor()
            let before = world.configReads.count
            _ = try census(monitor)
            let times = world.configReads.dropFirst(before)
            XCTAssertEqual(times.count, 40)
            let read = 0.08 + WirelessReading.Timing.configNext // four packets, and waiting for a fifth
            for (one, next) in zip(times, times.dropFirst()) { XCTAssertEqual(next - one, read + 0.6 + extra, accuracy: 0.001) }
        }
        // Started right after a read of the reader's.
        world.lastKeyAt = 0
        let monitor = monitor()
        world.time -= 5
        let end = world.time
        _ = try census(monitor)
        XCTAssertGreaterThanOrEqual(world.configReads[world.configReads.count - 40] - end, 0.6 - 1e-6)
    }

    func testItWaitsForTheKeysAndGivesUpAfterNinetySeconds() throws {
        world.onRequest = { [world] n in if n == 10 { world.isKeyHeld = true } }
        var releaseAt = TimeInterval.infinity
        world.onListen = { [world] in
            if world.isKeyHeld, releaseAt == .infinity { releaseAt = world.time + 10 }
            if world.time >= releaseAt, world.isKeyHeld { world.isKeyHeld = false; world.lastKeyAt = world.time }
        }
        XCTAssertEqual(try census().end, .finished)
        XCTAssertGreaterThanOrEqual(world.configReads[10] - world.configReads[9], 11, "ten seconds held, one second at rest")

        world.onListen = {}
        world.onRequest = { _ in }
        let monitor = monitor()
        world.onRequest = { [world, count = world.configReads.count] n in if n == count + 5 { world.isKeyHeld = true } }
        let start = world.time
        let report = try census(monitor)
        XCTAssertEqual(report.end, .timeout)
        XCTAssertEqual(report.reads.count, 5, "what was read is kept")
        XCTAssertEqual(world.time - start, 90, accuracy: 0.6)
    }

    /// Each ends it before the next request, and the report says which it was.
    func testWhatEndsIt() throws {
        var monitor: WirelessMonitor!
        let cases: [(CensusReport.End, () -> Void)] = [
            (.stopped, { monitor.stopCensus() }), (.stopped, { monitor.stop() }), (.notOnBluetooth, { self.world.place = .receiver }),
            (.notOnBluetooth, { self.world.place = .wired }), (.notOnBluetooth, { self.world.place = .absent }), (.noAccess, { self.world.permission = .denied }),
        ]
        for (n, (end, act)) in cases.enumerated() {
            world.place = .bluetooth
            world.permission = .granted
            world.onRequest = { _ in }
            monitor = self.monitor()
            let before = world.configReads.count
            world.onRequest = { if $0 == before + 7 { act() } }
            let report = try census(monitor)
            XCTAssertEqual(report.end, end, "case \(n)")
            XCTAssertEqual(report.reads.count, 7, "case \(n)")
            XCTAssertEqual(world.configReads.count, before + 7, "case \(n)")
        }
        // While it waits for the keys, too, and before it has begun.
        world.permission = .granted
        world.place = .bluetooth
        world.onRequest = { _ in }
        monitor = self.monitor()
        let sent = world.sent.count
        world.isKeyHeld = true
        world.onListen = { monitor.stopCensus() }
        XCTAssertEqual(try census(monitor).end, .stopped)
        world.isKeyHeld = false
        world.onListen = {}
        monitor.queue.suspend()
        try monitor.startCensus()
        world.place = .wired
        monitor.queue.resume()
        monitor.queue.sync {}
        XCTAssertEqual(monitor.labState().census.last?.end, .notOnBluetooth)
        XCTAssertEqual(world.sent.count, sent)
    }

    func testAKeyboardThatSaysNothingIsNotAskedFortyTimes() throws {
        let monitor = monitor()
        let before = world.configReads.count
        world.arrives = { $0 - before == 3 ? [0] : [] }
        let report = try census(monitor)
        XCTAssertEqual(report.end, .silence)
        XCTAssertEqual(report.reads.map(\.packets.count), [0, 0, 1, 0, 0, 0], "three in a row")
        world.openFailure = .refused(5)
        XCTAssertEqual(try census(monitor).end, .notOpened)
        XCTAssertEqual(world.configReads.count, before + 6)
    }

    // MARK: Who may start it

    func testWhenItCanBeStarted() throws {
        func code(_ work: () throws -> Void) -> String? { do { try work(); return nil } catch { return BridgeFailure(error).code } }
        for (place, access, expected) in [
            (.bluetooth, .granted, nil), (.receiver, .granted, "census_not_on_bluetooth"), (.wired, .granted, "census_not_on_bluetooth"),
            (.absent, .granted, "census_not_on_bluetooth"), (.bluetooth, .denied, "census_no_access"), (.bluetooth, .notDetermined, "census_no_access"),
        ] as [(WirelessPresence, WirelessAccess, String?)] {
            (world.place, world.permission) = (place, access)
            world.isKeyHeld = true // so that the reader looks and does not read
            let monitor = monitor()
            world.isKeyHeld = false
            monitor.queue.suspend()
            defer { monitor.queue.resume() }
            XCTAssertEqual(monitor.labState().census.isEnabled, expected == nil)
            XCTAssertEqual(code(monitor.startCensus), expected)
            if expected == nil {
                XCTAssertEqual(monitor.labState().census.running, .init(done: 0, wanted: 40))
                XCTAssertFalse(monitor.labState().census.isEnabled)
                XCTAssertEqual(code(monitor.startCensus), "census_running")
                monitor.stopCensus()
            }
        }
        world.place = .bluetooth
        world.permission = .granted
        let stopped = monitor()
        stopped.stop()
        XCTAssertFalse(stopped.labState().census.isEnabled)
        XCTAssertEqual(code(stopped.startCensus), "closing")
        let failures = CensusRefusal.allCases.map(\.failure)
        XCTAssertEqual(Set(failures.map(\.code)).count, 3)
        for failure in failures { XCTAssertNotEqual(failure.message.vi, failure.message.en) }
    }

    /// The page asks how far it is while it runs.
    func testItSaysHowFarItIs() throws {
        let monitor = monitor()
        let before = world.configReads.count
        var seen: [Int?] = []
        world.onRequest = { _ in seen.append(monitor.labState().census.running?.done) }
        _ = try census(monitor)
        XCTAssertEqual(seen, (0..<40).map(Optional.init))
        XCTAssertEqual(world.configReads.count, before + 40)
        XCTAssertTrue(monitor.labState().census.isEnabled, "and again")
    }
}
