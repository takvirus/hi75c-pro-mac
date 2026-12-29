import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// Frames as the keyboard sends them, built independently of the code under test.
enum WirelessFixture {
    static func packet(_ command: UInt8, count: UInt8, index: UInt8, sub: UInt8 = 0, _ payload: [UInt8]) -> [UInt8] {
        var frame: [UInt8] = [0x13, command, count, index, sub << 4 | UInt8(payload.count)] + payload
        frame += [UInt8](repeating: 0, count: 19 - frame.count)
        return frame + [UInt8(frame.reduce(0) { $0 + Int($1) } % 256)]
    }

    static func battery(_ percent: UInt8 = 100, _ flags: UInt8 = 1) -> [UInt8] { packet(0x4A, count: 1, index: 0, [percent, flags]) }

    static func config(_ packets: [Int], _ bytes: [UInt8] = Fixture.real.bytes) -> [[UInt8]] {
        packets.map { packet(0x44, count: 10, index: UInt8($0), Array(bytes[$0 * 14..<min($0 * 14 + 14, 128)])) }
    }

    /// The battery frame the keyboard sends unasked (research/wireless-write-study.md, section 6).
    static let push = packet(0x0A, count: 1, index: 0, [5, 0x64, 1, 0])
}

/// The Mac and the keyboard, with a clock that moves only when somebody waits.
private final class FakeWorld: WirelessLink, KeyActivity, @unchecked Sendable {
    var time: TimeInterval = 1000
    var place = WirelessPresence.bluetooth
    var permission = WirelessAccess.granted
    var lastKeyAt: TimeInterval = 0
    var isKeyHeld = false
    /// What each request brings: how long after it, and the frame.
    var replies: [WirelessRead: [(after: TimeInterval, frame: [UInt8])]] = [
        .battery: [(0.015, WirelessFixture.battery())],
        .config: WirelessFixture.config([0, 1, 5, 8]).enumerated().map { (0.015 * Double($0 + 1), $1) },
    ]
    var openFailure: WirelessOpenFailure?
    var onSend: ((WirelessRead) -> Void)?

    private(set) var sent: [(read: WirelessRead, at: TimeInterval)] = []
    private(set) var opened = 0
    private(set) var closed = 0
    private(set) var presenceChecks = 0
    private(set) var accessChecks = 0
    var accessRequests = 0
    private let lock = NSLock()
    private var entries: [WirelessLogEntry] = []
    var log: [WirelessLogEntry] { lock.withLock { entries } }

    func presence() -> WirelessPresence { presenceChecks += 1; return place }
    func access() -> WirelessAccess { accessChecks += 1; return permission }
    func requestAccess() -> Bool { accessRequests += 1; return false }
    func secondsSinceLastKeyEvent() -> TimeInterval { isKeyHeld ? 0.3 : time - lastKeyAt }
    func isAnyKeyDown() -> Bool { isKeyHeld }

    func withChannel<T>(_ body: (WirelessChannel) -> T) -> Result<T, WirelessOpenFailure> {
        if let openFailure { return .failure(openFailure) }
        opened += 1
        defer { closed += 1 }
        return .success(body(Channel(world: self)))
    }

    func withReceiver<T>(_ body: (ReceiverChannel) -> T) -> Result<T, WirelessOpenFailure> {
        XCTFail("the reader over Bluetooth opened the receiver")
        return .failure(.noDevice)
    }

    func withBluetoothWriter<T>(_ body: (BluetoothWriteChannel) -> T) -> Result<T, WirelessOpenFailure> {
        XCTFail("the reader opened the keyboard for writing")
        return .failure(.noDevice)
    }

    private final class Channel: WirelessChannel {
        let connectionID: UInt64? = 1
        private let world: FakeWorld
        private var waiting: [(at: TimeInterval, frame: [UInt8])] = []
        init(world: FakeWorld) { self.world = world }

        func send(_ read: WirelessRead) -> Int32 {
            world.sent.append((read, world.time))
            waiting += (world.replies[read] ?? []).map { (world.time + $0.after, $0.frame) }
            waiting.sort { $0.at < $1.at }
            world.onSend?(read)
            return 0
        }

        func nextReport(within seconds: TimeInterval) -> [UInt8]? {
            guard seconds > 0 else { return nil }
            guard let next = waiting.first, next.at <= world.time + seconds else {
                world.time += seconds
                return nil
            }
            waiting.removeFirst()
            world.time = max(world.time, next.at)
            return next.frame
        }
    }

    func monitor(isVisible: Bool = true, hasTimer: Bool = false) -> WirelessMonitor {
        let monitor = WirelessMonitor(
            link: self, desk: nil, keys: self, log: { [unowned self] entry, _ in lock.withLock { entries.append(entry) } }, hasTimer: hasTimer,
            uptime: { [unowned self] in time }, date: { [unowned self] in Date(timeIntervalSince1970: time) })
        monitor.setVisible(isVisible)
        return monitor
    }

    /// Two ticks a second, as in the app while something is pending.
    func pass(_ seconds: TimeInterval, _ monitor: WirelessMonitor) {
        let end = time + seconds
        while time < end {
            monitor.step()
            time += 0.5
        }
    }

    /// Ticks when the timer of the app would. Returns how many there were.
    @discardableResult
    func passAtItsPace(_ seconds: TimeInterval, _ monitor: WirelessMonitor, each: (WirelessMonitor.Pace) -> Void = { _ in }) -> Int {
        let end = time + seconds
        var ticks = 0
        while time < end, monitor.queue.sync(execute: { monitor.pace }) != .none {
            let start = time
            monitor.step()
            ticks += 1
            let pace = monitor.queue.sync { monitor.pace }
            each(pace)
            time = max(time, start + (pace.interval ?? 0))
        }
        time = max(time, end)
        return ticks
    }

    func typeKey() { lastKeyAt = time }
    var reasons: [WirelessReadReason] { log.compactMap { if case .readStarted(let reason) = $0 { reason } else { nil } } }
}

extension WirelessMonitor {
    /// A tick where the app has them, on the queue.
    fileprivate func step() { queue.sync { tick() } }
}

final class WirelessTests: XCTestCase {
    private let world = FakeWorld()

    // MARK: How often it looks

    /// Everything `State` holds is named here: what makes something pending, with the pace it asks for,
    /// and what does not. A new property is in neither, and fails until somebody has decided.
    func testPaceForEveryPropertyOfTheState() {
        typealias State = WirelessMonitor.State
        let idle = State(isVisible: true, presence: .bluetooth, access: .granted)
        let flags: [String: (change: (inout State) -> Void, pace: WirelessMonitor.Pace)] = [
            "isVisible": ({ $0.isVisible.toggle() }, .none),
            "hasItem": ({ $0.hasItem.toggle() }, .slow), // the window asks for more than that
            "isStopped": ({ $0.isStopped.toggle() }, .none),
            "isFirstReadDue": ({ $0.isFirstReadDue.toggle() }, .fast),
            "isBatteryDue": ({ $0.isBatteryDue.toggle() }, .slow), // for the item alone, and that waits for its own look
            "isMenuOpen": ({ $0.isMenuOpen.toggle() }, .fast), // and nothing was read for it yet
            "isMenuReadOver": ({ $0.isMenuReadOver.toggle() }, .slow),
            "isAskedFor": ({ $0.isAskedFor.toggle() }, .fast),
            "isReading": ({ $0.isReading.toggle() }, .fast),
            "writes": ({ $0.writes += 1 }, .fast),
        ]
        let facts: Set = ["freshSince", "settingsReadAt", "presence", "access", "lastRead", "battery", "config", "receiverRead", "receiverBlock"]
        let properties = Mirror(reflecting: idle).children.map { (name: $0.label ?? "?", value: $0.value) }
        XCTAssertEqual(Set(properties.map(\.name)), facts.union(flags.keys), "a property nobody decided the pace for")
        for (name, value) in properties where value is Bool || value is Int {
            XCTAssertNotNil(flags[name], "\(name) may make something pending")
        }
        XCTAssertEqual(WirelessMonitor.pace(for: idle, hasCensus: false), .slow, "control: nothing is pending")
        XCTAssertEqual(WirelessMonitor.pace(for: idle, hasCensus: true), .fast)
        for (name, flag) in flags {
            var state = idle
            flag.change(&state)
            let changed = zip(Mirror(reflecting: idle).children, Mirror(reflecting: state).children)
                .filter { "\($0.value)" != "\($1.value)" }.map { $1.label ?? "?" }
            XCTAssertEqual(changed, [name], "control: this and nothing else is changed")
            XCTAssertEqual(WirelessMonitor.pace(for: state, hasCensus: false), flag.pace, name)
            // Nothing makes up for a page that nobody sees, or an app that is closing.
            for hide in [{ ($0.isVisible, $0.hasItem) = (false, false) }, { $0.isStopped = true }] as [(inout State) -> Void] {
                var hidden = state
                hide(&hidden)
                if !["isVisible", "hasItem"].contains(name) { XCTAssertEqual(WirelessMonitor.pace(for: hidden, hasCensus: true), .none, name) }
            }
        }
        // With only the item in the menu bar: what the user has asked for is as urgent, and all else can
        // wait, the first read as well: the keyboard wakes a hundred times a day.
        for watcher in WirelessMonitor.Watcher.allCases {
            let state = State(isVisible: watcher == .window, hasItem: watcher != .nobody, presence: .bluetooth, access: .granted)
            XCTAssertEqual(state.watcher, watcher)
            let idlePace: WirelessMonitor.Pace = switch watcher { case .window: .slow; case .item: .item; case .nobody: .none }
            XCTAssertEqual(WirelessMonitor.pace(for: state, hasCensus: false), idlePace, "\(watcher)")
            XCTAssertEqual(WirelessMonitor.pace(for: state, hasCensus: true), watcher == .nobody ? .none : .fast, "\(watcher)")
            for (name, flag) in flags where flag.pace == .fast {
                var pending = state
                flag.change(&pending)
                let isPatient = watcher == .item && name == "isFirstReadDue"
                XCTAssertEqual(WirelessMonitor.pace(for: pending, hasCensus: false), watcher == .nobody ? .none : isPatient ? .item : .fast, "\(watcher), \(name)")
            }
            var stopped = state
            stopped.isStopped = true
            XCTAssertEqual([stopped.watcher, State(isVisible: watcher == .window).watcher], [.nobody, watcher == .window ? .window : .nobody])
        }
        // Without the permission there is nothing to be fast for, although the first read is due.
        for presence in [nil, .wired, .absent, .bluetooth, .receiver] as [WirelessPresence?] {
            for access in [nil, .notDetermined, .denied, .granted] as [WirelessAccess?] {
                for isDue in [false, true] {
                    let state = State(isVisible: true, presence: presence, access: access, isFirstReadDue: isDue)
                    let place = "\(String(describing: presence)) \(String(describing: access)) \(isDue)"
                    XCTAssertEqual(WirelessMonitor.pace(for: state, hasCensus: false), isDue && access == .granted ? .fast : .slow, place)
                }
            }
        }
    }

    /// What is pending may also be kept outside `State`, as the census is.
    func testEveryPropertyOfTheMonitorIsKnownToThePace() {
        let monitor = world.monitor()
        XCTAssertEqual(Mirror(reflecting: monitor).children.compactMap(\.label), [
            "link", "desk", "keys", "log", "uptime", "date", "chance", "queue", "lock",
            "state", "census", // these two are what `pace(for:hasCensus:)` takes
            "lastStart", "lastEnd", "lastAccessCheck", "connection",
            "lastBattery", "batteryAskedAt", "notedAccess", // what is shown again, and what the log was told
            "isWaitNoted", "timer", "pace", "hasTimer",
            "onChange", "told", // whom to tell, and what they were told
        ])
    }

    /// `BluetoothDesk` no longer trusts what it read over the receiver after a longer gap between two looks.
    func testThePacesAreCloseEnoughForTheDesk() {
        XCTAssertEqual(WirelessMonitor.Pace.allCases.map(\.interval), [nil, 10, 2, 0.5])
        XCTAssertEqual(WirelessMonitor.Pace.allCases.map(\.leeway), [0, 2, 0.4, 0.1])
        // Not that of the item: what it then no longer trusts serves the experiments of the lab, which are
        // in a window, and where it was looked at closely again; see `testTheItemDoesNotLockTheLighting`.
        for pace in WirelessMonitor.Pace.allCases where pace != .item {
            XCTAssertLessThan(2 * ((pace.interval ?? 0) + pace.leeway), BluetoothDesk.longestGap, "\(pace): two looks")
        }
    }

    func testLooksInAnIdleMinute() {
        // The fake has no receiver to open, so over it only without the permission.
        let situations: [(WirelessPresence, WirelessAccess)] = [
            (.wired, .granted), (.bluetooth, .granted), (.absent, .granted), (.bluetooth, .denied), (.receiver, .denied), (.receiver, .notDetermined),
        ]
        for (place, access) in situations {
            let world = FakeWorld()
            (world.place, world.permission) = (place, access)
            let monitor = world.monitor()
            world.pass(10, monitor)
            let (before, reads) = (world.presenceChecks, world.sent.count)
            world.pass(60, monitor)
            XCTAssertEqual(world.presenceChecks - before, 120, "control: \(place), at the old pace")
            let ticks = world.presenceChecks
            world.passAtItsPace(60, monitor)
            let looks = world.presenceChecks - ticks
            print("looks in an idle minute, \(place), \(access): \(ticks - before) before, \(looks) after")
            XCTAssertEqual(looks, 30, "\(place), \(access)")
            XCTAssertEqual(world.sent.count, reads, "\(place): nothing is read by the clock")
            monitor.setVisible(false)
            XCTAssertEqual(world.passAtItsPace(60, monitor), 0, "hidden")
            monitor.setVisible(true)
            XCTAssertGreaterThan(world.passAtItsPace(60, monitor), 0, "control")
            monitor.stop()
            XCTAssertEqual(world.passAtItsPace(60, monitor), 0, "stopped")
        }
    }

    /// Given while the app is running: seen at the next slow look, and the first read follows at once.
    func testThePermissionIsSeenAtTheSlowPace() {
        world.permission = .denied
        let monitor = world.monitor()
        world.passAtItsPace(20, monitor)
        XCTAssertEqual(world.sent.count, 0, "control")
        world.permission = .granted
        let given = world.time
        world.passAtItsPace(10, monitor)
        XCTAssertEqual(world.reasons, [.firstSeen])
        XCTAssertLessThanOrEqual((world.sent.first?.at ?? .infinity) - given, 2)
    }

    /// While the keys keep it waiting it looks twice a second, and slowly again when it is done.
    func testLooksWhileAReadIsAskedFor() {
        let monitor = world.monitor()
        world.passAtItsPace(10, monitor)
        world.isKeyHeld = true
        monitor.refresh()
        let before = world.presenceChecks
        var paces: [WirelessMonitor.Pace] = []
        world.passAtItsPace(20, monitor) { paces.append($0) }
        XCTAssertEqual(Set(paces), [.fast])
        world.isKeyHeld = false
        world.lastKeyAt = world.time
        let released = world.time
        paces = []
        world.passAtItsPace(40, monitor) { paces.append($0) }
        let looks = world.presenceChecks - before
        print("looks in a minute with a read asked for: \(looks)")
        XCTAssertEqual(world.reasons, [.firstSeen, .user])
        XCTAssertEqual(paces.last, .slow)
        XCTAssertEqual(paces.lastIndex(of: .fast).map { $0 < 4 }, true, "slow as soon as it was read")
        XCTAssertLessThan(looks, 70, "about 40 while it waits, and 20 after")
        XCTAssertGreaterThanOrEqual(looks, 60)
        let start = world.sent.filter { $0.at >= released }.map(\.at).min() ?? .infinity
        XCTAssertLessThanOrEqual(start - released, WirelessMonitor.quietTime + 0.5, "as soon as before")
    }

    /// The price: a read nobody asked for waits for the next slow look. One that was asked for does not.
    func testOnlyReadsNobodyAskedForStartLater() {
        let slow = WirelessMonitor.Pace.slow.interval ?? 0
        /// From `change` to the first request, in the worst case: right after a slow look.
        func delay(_ change: (FakeWorld, WirelessMonitor) -> Void, from start: (FakeWorld) -> Void = { _ in }) -> TimeInterval {
            let world = FakeWorld()
            start(world)
            let monitor = world.monitor()
            world.passAtItsPace(20, monitor)
            monitor.step()
            let look = world.time
            world.time += 0.01
            change(world, monitor)
            let changed = world.time
            monitor.queue.sync {} // the tick of `refresh`
            if world.sent.allSatisfy({ $0.at < changed }) { world.time = max(world.time, look + (monitor.queue.sync { monitor.pace }.interval ?? 0)) }
            world.passAtItsPace(20, monitor)
            return (world.sent.map(\.at).first { $0 >= changed } ?? .infinity) - changed
        }
        let typed = delay({ world, _ in world.typeKey() })
        XCTAssertGreaterThan(typed, WirelessMonitor.quietTime + 0.5, "control: later than at the old pace")
        XCTAssertLessThanOrEqual(typed, WirelessMonitor.quietTime + slow)
        let seen = delay({ world, _ in world.place = .bluetooth }, from: { $0.place = .absent })
        XCTAssertGreaterThan(seen, 0.5, "control")
        XCTAssertLessThanOrEqual(seen, slow)
        XCTAssertEqual(delay({ _, monitor in monitor.refresh() }), 0, "at once")
    }

    /// What a write did is read back as soon as before: the end of the write changes the pace, not the next look.
    func testAWriteAndACensusChangeThePaceThemselves() throws {
        let bench = try BluetoothBench(isLightingOn: true)
        try bench.gather()
        bench.pass(20)
        let pace = { bench.monitor.queue.sync { bench.monitor.pace } }
        XCTAssertEqual(pace(), .slow, "control: nothing is pending")
        XCTAssertNil(bench.light(.init(effectId: 6)))
        XCTAssertEqual(pace(), .fast)
        bench.pass(20)
        XCTAssertEqual(pace(), .slow)
        try bench.census()
        XCTAssertEqual(pace(), .slow, "it is over")
    }

    /// With the timer of the app, in real time.
    func testTheTimerFollowsThePace() {
        let monitor = world.monitor(hasTimer: true)
        func looks(in seconds: TimeInterval) -> Int {
            let before = monitor.queue.sync { world.presenceChecks }
            Thread.sleep(forTimeInterval: seconds)
            return monitor.queue.sync { world.presenceChecks } - before
        }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(monitor.queue.sync { world.reasons }, [.firstSeen], "at once, not after the first interval")
        XCTAssertLessThanOrEqual(looks(in: 1.5), 1, "slow")
        monitor.queue.sync { world.isKeyHeld = true }
        monitor.refresh()
        XCTAssertGreaterThanOrEqual(looks(in: 2.2), 4, "fast while it waits: one at once, then two a second")
        monitor.queue.sync { (world.isKeyHeld, world.time) = (false, world.time + 10) }
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(monitor.queue.sync { world.reasons }, [.firstSeen, .user])
        XCTAssertLessThanOrEqual(looks(in: 1.5), 1, "slow again")
        monitor.setVisible(false)
        XCTAssertEqual(looks(in: 2.6), 0, "hidden")
        monitor.stop()
    }

    // MARK: Which device

    /// The real descriptor of the keyboard over Bluetooth, from research/bluetooth-probe-20261226.
    private static let descriptor = """
        05010906A101850105 0719E029E7150025017501950881029501750881019505750815 0026FF0005071900 29FF8100
        05FF09037508950181029505750105081901290591029501750391 01C00602FF0902A1018513150026FF0075089513
        0902810009029100C005010906A101850205071500250119 00299F95A075018102C0050C0901A1018503150026800319002A800375109501
        8100C005010980A1018504198129832501950375018102950175058101C005010902A10185050901A10005091901290515002501950575018102
        950175038101050109300931160180 26FF7F751095028106093815 81257F750895018106C0C0
        """

    private func properties(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> [String: Any] {
        let bytes = try XCTUnwrap(Hex.parse(Self.descriptor.filter { !$0.isWhitespace }))
        XCTAssertEqual(bytes.count, 246, "control: as many as the probe read")
        func element(_ type: Int, _ id: Int, _ page: Int) -> [String: Any] { ["Type": type, "ReportID": id, "UsagePage": page] }
        var result: [String: Any] = [
            "Product": "LB Hi75C Pro 5.0 ", "Transport": "Bluetooth Low Energy", "VendorID": 0x3554, "ProductID": 0xFA07,
            "MaxInputReportSize": 21, "ReportDescriptor": Data(bytes),
            "Elements": [["Type": 513, "ReportID": 0, "UsagePage": 1, "Elements": [
                element(2, 1, 7), element(3, 1, 0xFF), element(2, 2, 7), element(1, 3, 0x0C), element(1, 4, 1), element(2, 5, 9),
                element(1, 0x13, 0xFF02), element(129, 0x13, 0xFF02), element(129, 1, 8),
            ]] as [String: Any]],
        ]
        change(&result)
        return result
    }

    func testTheRealKeyboardCanBeReadAndOnlyItsVendorReportIsLookedAt() throws {
        let info = WirelessDeviceInfo(properties: try properties())
        XCTAssertEqual(info.loggable, [0x13])
        XCTAssertTrue(info.isReadable)
        XCTAssertEqual(info.maxInputReportSize, 21)
        for (name, change) in [
            ("no descriptor", { $0["ReportDescriptor"] = nil }), ("no element tree", { $0["Elements"] = nil }),
            ("the system sees keys in it", { $0["Elements"] = [["Type": 2, "ReportID": 0x13, "UsagePage": 7]] }),
            ("nothing", { $0 = [:] }),
        ] as [(String, (inout [String: Any]) -> Void)] {
            let info = WirelessDeviceInfo(properties: try properties(change))
            XCTAssertEqual(info.loggable, [], name)
            XCTAssertFalse(info.isReadable, name)
        }
    }

    // MARK: The parts of a config

    func testOffsetsAreThoseOfTheDriver() {
        typealias Offset = PartialWirelessConfig.Offset
        XCTAssertEqual(
            [Offset.debounce, Offset.gameFlag, Offset.effectID, Offset.sleepTimer, Offset.knobMode, Offset.osMode],
            [ConfigField.debounce, ConfigField.customFlag, ConfigField.effectID, ConfigField.sleepTimer, ConfigField.knobMode, ConfigField.osMode])
        XCTAssertEqual(Offset.effectsWithSlot, ConfigEdit.effects)
        for effect in ConfigEdit.effects { XCTAssertEqual(Offset.slot(of: effect), SlotHypothesis.a.slotOffset(effect: UInt8(effect))) }
        XCTAssertEqual(Offset.slot(of: 1), 58)
    }

    private func partial(_ frames: [[UInt8]]) -> PartialWirelessConfig {
        var config = PartialWirelessConfig()
        for frame in frames { _ = config.add(frame) }
        return config
    }

    /// Over all 1024 sets of packets and all 18 effects with a slot: a value is there exactly when its packet is.
    func testAMissingPacketMeansNoValue() {
        var population = 0
        for effect in 1...18 {
            var bytes = (0..<128).map { UInt8($0) }
            bytes[10] = UInt8(effect)
            let frames = WirelessFixture.config(Array(0..<10), bytes)
            for set in 0..<1024 {
                let packets = (0..<10).filter { set & 1 << $0 != 0 }
                let config = partial(packets.map { frames[$0] })
                XCTAssertEqual(config.packets, packets)
                let first = packets.contains(0), second = packets.contains(1)
                XCTAssertEqual([config.debounce, config.gameFlag, config.effectID], first ? [3, 9, effect] : [nil, nil, nil])
                XCTAssertEqual([config.sleepTimer, config.knobMode, config.osMode], second ? [24, 26, 27] : [nil, nil, nil])
                XCTAssertEqual(config.holdsSettings, first || second)
                let offset = 58 + 2 * (effect - 1)
                let isThere = first && packets.contains(offset / 14)
                XCTAssertEqual(config.currentSlot, isThere
                    ? .init(brightness: offset, speed: (offset + 1) >> 4, color: (offset + 1) & 15) : nil, "effect \(effect), \(packets)")
                population += 1
            }
        }
        XCTAssertEqual(population, 18 * 1024)
        for effect in [0, 19, 200, 255] as [UInt8] {
            let config = partial(WirelessFixture.config(Array(0..<10), Fixture.config(effect: effect).bytes))
            XCTAssertEqual(config.effectID, Int(effect))
            XCTAssertNil(config.currentSlot, "\(effect)")
        }
    }

    /// Two of the frames in research/bluetooth-probe-20261226/run-9.log.
    func testRealFrames() throws {
        let config = partial(try [
            "13 44 0A 00 0E 00 03 03 02 00 00 04 04 07 00 00 20 01 00 A7", "13 44 0A 01 0E 02 00 00 00 01 00 02 01 00 FF 02 00 01 02 7A",
        ].map { try XCTUnwrap(Hex.parse($0.replacingOccurrences(of: " ", with: ""))) })
        XCTAssertEqual(config.packets, [0, 1])
        XCTAssertEqual([config.effectID, config.gameFlag, config.debounce, config.sleepTimer, config.knobMode, config.osMode], [0, 0, 2, 2, 1, 2])
    }

    func testDamagedAndForeignFramesAreRefused() {
        let good = WirelessFixture.config([5])[0]
        var config = PartialWirelessConfig()
        XCTAssertTrue(config.add(good), "control")
        for position in 0..<20 {
            var bad = good
            bad[position] ^= 0x21
            var config = PartialWirelessConfig()
            XCTAssertFalse(config.add(bad), "byte \(position)")
            XCTAssertEqual(config, PartialWirelessConfig())
        }
        let payload = [UInt8](repeating: 1, count: 14)
        for (name, frame) in [
            ("another command", WirelessFixture.packet(0x4A, count: 10, index: 5, payload)),
            ("unasked", WirelessFixture.push), ("another count", WirelessFixture.packet(0x44, count: 9, index: 5, payload)),
            ("error bit", WirelessFixture.packet(0x44, count: 0x8A, index: 5, payload)),
            ("index 10", WirelessFixture.packet(0x44, count: 10, index: 10, payload)),
            ("another sub", WirelessFixture.packet(0x44, count: 10, index: 5, sub: 1, payload)),
            ("too short", WirelessFixture.packet(0x44, count: 10, index: 5, [1, 2])),
            ("the last one too long", WirelessFixture.packet(0x44, count: 10, index: 9, payload)), ("nothing", []),
        ] {
            var config = PartialWirelessConfig()
            XCTAssertFalse(config.add(frame), name)
        }
        for (name, frame) in [
            ("config", good), ("unasked", WirelessFixture.push), ("two packets", WirelessFixture.packet(0x4A, count: 2, index: 0, [1, 2])),
            ("three bytes", WirelessFixture.packet(0x4A, count: 1, index: 0, [1, 2, 3])), ("damaged", WirelessFixture.battery().dropLast() + [0]),
        ] { XCTAssertNil(WirelessBattery(frame), name) }
    }

    func testAContradictedPacketIsNotShown() {
        let one = WirelessFixture.config([0])[0], other = WirelessFixture.config([0], Fixture.config(effect: 3).bytes)[0]
        XCTAssertEqual(partial([one, one]).packets, [0], "the same twice is fine")
        for frames in [[one, other], [one, other, one], [one, other, other]] { XCTAssertEqual(partial(frames).packets, []) }
    }

    func testBatteryFlags() {
        for flags in UInt8.min...UInt8.max {
            XCTAssertEqual(WirelessBattery(WirelessFixture.battery(0, flags))?.isOnUSBPower, flags & 0x10 != 0, "\(flags)")
        }
    }

    // MARK: One read

    func testOneReadAsksTwiceWithAPauseAndCloses() throws {
        let monitor = world.monitor()
        monitor.step()
        XCTAssertEqual(world.sent.map(\.read), [.battery, .config])
        XCTAssertEqual(world.sent[1].at - world.sent[0].at, 0.5 + 0.015, accuracy: 0.001)
        XCTAssertEqual([world.opened, world.closed], [1, 1])
        XCTAssertLessThan(world.time - 1000, 1.5, "it does not sit out the whole time")
        let reply = monitor.snapshot()
        XCTAssertEqual(reply.lastRead, .answered)
        XCTAssertEqual(reply.battery, .init(percent: 100, isOnUSBPower: false, readAt: reply.battery?.readAt ?? "", isOld: false))
        let config = try XCTUnwrap(reply.config)
        XCTAssertEqual([config.effectId, config.gameFlag, config.osMode], [10, 9, 27].map { Int(Fixture.real[$0]) })
        XCTAssertEqual([config.sleepTimer, config.knobMode, config.debounce], [24, 26, 3].map { Int(Fixture.real[$0]) })
        XCTAssertFalse(config.isOld)
        XCTAssertEqual(world.log.map(\.text), [
            "reader started", "keyboard: bluetooth", "access: granted", "read: first seen",
            "asked for battery: kIOReturnSuccess 0x00000000", "battery after 15 ms: percent 100, flags 0x01",
            "asked for config: kIOReturnSuccess 0x00000000", "config, first packet after 15 ms: packets 0 1 5 8",
            "config bytes over Bluetooth: 0 [00 03 03 02 00 00 04 04 07 00 08 20 03 00], 1 [00 00 00 00 01 00 02 01 00 FF 02 00 00 03], "
                + "5 [04 37 00 37 04 37 04 37 04 37 04 27 04 17], 8 [07 44 07 44 04 00 04 04 04 04 04 04 04 04]",
        ])
    }

    func testALateBatteryReplyAndFramesNobodyAskedForDoNoHarm() {
        world.replies[.battery] = [(0.01, WirelessFixture.push), (1.2, WirelessFixture.battery(42))]
        world.replies[.config]?.insert((0.02, WirelessFixture.push), at: 0)
        let monitor = world.monitor()
        monitor.step()
        XCTAssertEqual(monitor.snapshot().battery?.percent, 42)
        XCTAssertNotNil(monitor.snapshot().config)
        XCTAssertGreaterThanOrEqual(world.sent[1].at - world.sent[0].at, 1.5)
    }

    func testNoRequestIsSentWhileAKeyIsInUse() {
        // Between the look at the keys and the first request.
        var looks = 0
        let monitor = world.monitor()
        world.isKeyHeld = true
        world.pass(10, monitor)
        XCTAssertEqual(world.opened, 0, "a key is down")
        world.isKeyHeld = false
        // Between the two requests.
        world.onSend = { [world] _ in
            looks += 1
            if looks == 1 { world.lastKeyAt = world.time + 0.2 }
        }
        monitor.step()
        XCTAssertEqual(world.sent.map(\.read), [.battery])
        XCTAssertEqual(world.log.last, .postponed(.config))
        XCTAssertNotNil(monitor.snapshot().battery)
        XCTAssertNil(monitor.snapshot().config)
        world.pass(10, monitor)
        XCTAssertEqual(world.sent.map(\.read), [.battery, .battery, .config], "made up for later")
        XCTAssertEqual(world.reasons, [.firstSeen, .activityEnded])
    }

    // MARK: When

    func testNothingIsReadByTheClock() {
        let monitor = world.monitor()
        world.pass(3600, monitor)
        XCTAssertEqual(world.reasons, [.firstSeen])
        XCTAssertGreaterThan(world.presenceChecks, 7000, "control: it did look at the system")
    }

    func testAReadFollowsTypingOnceItHasEnded() {
        let monitor = world.monitor()
        monitor.step()
        world.pass(20, monitor)
        for _ in 0..<30 { // 15 s of typing
            world.typeKey()
            world.pass(0.5, monitor)
        }
        XCTAssertEqual(world.reasons, [.firstSeen])
        let ended = world.lastKeyAt
        world.pass(60, monitor)
        XCTAssertEqual(world.reasons, [.firstSeen, .activityEnded])
        let start = world.sent[2].at
        XCTAssertGreaterThanOrEqual(start - ended, 1)
        XCTAssertLessThanOrEqual(start - ended, 1.6)
    }

    /// A word every two seconds for ten minutes.
    func testReadsAreNeverCloserThanFiveSeconds() {
        let monitor = world.monitor()
        for _ in 0..<300 {
            world.typeKey()
            world.pass(2, monitor)
        }
        let starts = world.sent.filter { $0.read == .battery }.map(\.at)
        XCTAssertGreaterThan(starts.count, 60, "control")
        for (one, next) in zip(starts, starts.dropFirst()) { XCTAssertGreaterThan(next - one, 5) }
        // Nor when the connection comes and goes.
        let before = world.sent.count
        let from = world.time
        for _ in 0..<20 {
            world.place = .absent
            world.pass(0.5, monitor)
            world.place = .bluetooth
            world.pass(0.5, monitor)
        }
        XCTAssertLessThanOrEqual(world.sent.count - before, 2 * Int((world.time - from) / 5 + 1))
    }

    func testTheButtonReadsAtOnceButNotOverTheKeys() {
        let monitor = world.monitor()
        monitor.step()
        world.time += 1
        world.typeKey() // the button itself, pressed with the space bar
        monitor.refresh()
        XCTAssertTrue(monitor.snapshot().isReading)
        monitor.step()
        XCTAssertEqual(world.reasons, [.firstSeen])
        XCTAssertEqual(world.log.last, .postponed(.battery), "the log says what it waits for")
        world.pass(3, monitor)
        XCTAssertEqual(world.reasons, [.firstSeen, .user])
        XCTAssertFalse(monitor.snapshot().isReading)
    }

    func testNothingHappensOutOfViewOrAfterTheEnd() {
        let monitor = world.monitor(isVisible: false)
        world.pass(30, monitor)
        XCTAssertEqual([world.presenceChecks, world.accessChecks, world.opened], [0, 0, 0])
        monitor.setVisible(true)
        world.pass(1, monitor)
        XCTAssertEqual(world.reasons, [.firstSeen], "control: in view it reads")
        // Typing meanwhile counts once the window is back.
        monitor.setVisible(false)
        world.time += 10
        world.typeKey()
        world.pass(30, monitor)
        XCTAssertEqual(world.reasons, [.firstSeen])
        monitor.setVisible(true)
        world.pass(5, monitor)
        XCTAssertEqual(world.reasons, [.firstSeen, .activityEnded])
        monitor.stop()
        world.typeKey()
        world.pass(30, monitor)
        XCTAssertEqual(world.reasons.count, 2)
    }

    func testOnTheCableOrWithNothingListedNothingIsRead() {
        for place in [WirelessPresence.wired, .absent] {
            let world = FakeWorld()
            world.place = place
            let monitor = world.monitor()
            world.pass(30, monitor)
            XCTAssertEqual([world.opened, world.accessChecks], [0, 0], place.rawValue)
            XCTAssertFalse(monitor.snapshot().isSeen)
        }
        let monitor = world.monitor()
        monitor.step()
        XCTAssertNotNil(monitor.snapshot().config)
        world.place = .wired
        monitor.step()
        let reply = monitor.snapshot()
        XCTAssertEqual([reply.isSeen, reply.battery != nil, reply.config != nil], [false, false, false], "forgotten")
        world.place = .bluetooth
        world.pass(10, monitor)
        XCTAssertEqual(world.reasons, [.firstSeen, .firstSeen])
    }

    // MARK: What is kept

    func testValuesStayAndAreMarkedOldWhenNothingAnswers() throws {
        let monitor = world.monitor()
        monitor.step()
        let fresh = monitor.snapshot()
        let replies = world.replies
        world.replies = [:]
        world.time += 60
        world.typeKey()
        world.pass(10, monitor)
        var reply = monitor.snapshot()
        XCTAssertEqual(reply.lastRead, .noAnswer)
        XCTAssertEqual(world.log.last, .asleep)
        XCTAssertEqual([reply.battery?.isOld, reply.config?.isOld], [true, true])
        XCTAssertEqual([reply.battery?.readAt, reply.config?.readAt], [fresh.battery?.readAt, fresh.config?.readAt])
        XCTAssertEqual(reply.config?.effectId, fresh.config?.effectId)
        // One of the two answers again.
        world.replies = [.battery: replies[.battery]!]
        world.typeKey()
        world.pass(10, monitor)
        reply = monitor.snapshot()
        XCTAssertEqual([reply.lastRead == .answered, reply.battery?.isOld, reply.config?.isOld], [true, false, true])
        XCTAssertNotEqual(reply.battery?.readAt, fresh.battery?.readAt)
    }

    /// The slot of effect 8 sits in packet 5: there in the first read, gone in the second, although
    /// the effect is the same.
    func testNothingIsMergedFromAnEarlierRead() throws {
        let effect8 = Fixture.real([10: 8]).bytes
        world.replies[.config] = WirelessFixture.config([0, 1, 5, 8], effect8).map { (0.02, $0) }
        let monitor = world.monitor()
        monitor.step()
        XCTAssertNotNil(monitor.snapshot().config?.slot)
        world.replies[.config] = WirelessFixture.config([0, 9], effect8).map { (0.02, $0) }
        world.time += 60
        world.typeKey()
        world.pass(10, monitor)
        let config = try XCTUnwrap(monitor.snapshot().config)
        XCTAssertEqual(config.effectId, 8)
        XCTAssertNil(config.slot)
        XCTAssertEqual([config.sleepTimer, config.knobMode, config.osMode], [nil, nil, nil])
        // Without any setting there is nothing to show: what was there stays, as old.
        world.replies[.config] = WirelessFixture.config([5, 8], effect8).map { (0.02, $0) }
        world.time += 60
        world.typeKey()
        world.pass(10, monitor)
        XCTAssertEqual(monitor.snapshot().config?.effectId, 8)
        XCTAssertEqual(monitor.snapshot().config?.isOld, true)
    }

    func testADeviceThatDoesNotOpenIsNotTriedAgainByItself() {
        world.openFailure = .refused(5)
        let monitor = world.monitor()
        world.pass(600, monitor)
        XCTAssertEqual(world.log.filter { $0 == .notOpened(.refused(5)) }.count, 1)
        XCTAssertEqual(monitor.snapshot().lastRead, .failed)
    }

    // MARK: Permission

    func testWithoutThePermissionNothingIsOpenedAndNobodyIsAsked() {
        for permission in [WirelessAccess.denied, .notDetermined, .other(7)] {
            let world = FakeWorld()
            world.permission = permission
            let monitor = world.monitor()
            for _ in 0..<100 {
                world.typeKey()
                world.pass(3, monitor)
                monitor.refresh()
            }
            XCTAssertEqual([world.opened, world.accessRequests], [0, 0], permission.name)
            XCTAssertEqual(monitor.snapshot().access, permission.name)
            XCTAssertFalse(monitor.snapshot().isReading)
            XCTAssertLessThan(world.accessChecks, 200)
            // Once it is given, the first read follows without a click.
            world.permission = .granted
            world.pass(5, monitor)
            XCTAssertEqual(world.reasons, [.firstSeen])
            // Taken away again: what was read stays, as old.
            XCTAssertEqual([monitor.snapshot().battery?.isOld, monitor.snapshot().config?.isOld], [false, false])
            world.permission = permission
            world.typeKey()
            world.pass(10, monitor)
            XCTAssertEqual(world.opened, 1)
            XCTAssertEqual([monitor.snapshot().battery?.isOld, monitor.snapshot().config?.isOld], [true, true])
        }
    }

    // MARK: The page's side

    private func bridge(_ access: BridgeService.Access, _ monitor: WirelessMonitor?, settings: @escaping @Sendable () -> Void = {}, reopen: @escaping @Sendable () -> Void = {}) throws -> BridgeService {
        let folder = try TemporaryFolder()
        addTeardownBlock { withExtendedLifetime(folder) {} }
        return BridgeService(
            controller: Controller(
                openTransport: { XCTFail("not the cable's business"); throw Hi75Error.deviceNotFound }, listDevices: { [] },
                supportDirectory: folder.url), access: access, wireless: monitor,
            language: LanguageSetting(.vi, store: nil) { _ in }, setup: SetupSetting(SetupProgress(), store: nil), openSettings: settings,
            reopen: reopen)
    }

    private final class Box: @unchecked Sendable { var reply: BridgeService.Reply?; var count = 0 }

    private func send(_ method: AppMethod, _ params: [String: Any] = [:], to service: BridgeService) -> BridgeService.Reply? {
        let box = Box(), done = expectation(description: "answered")
        service.submit(["method": method.rawValue, "params": params], from: BridgeSender(isMainFrame: true, scheme: "hi75", host: "app", port: 0)) {
            box.reply = $0
            done.fulfill()
        }
        // macOS may take its time over the login items; all the others are answered at once, and not on a queue.
        if [.appState, .appSetMenuBar, .appSetOpenAtLogin].contains(method) { wait(for: [done], timeout: 5) } else { wait(for: [done], timeout: 0) }
        return box.reply
    }

    private func code(_ reply: BridgeService.Reply?) -> String? { if case .failure(let failure) = reply { failure.code } else { nil } }

    /// Each click does its one thing, once.
    func testOnlyTheMethodsMadeForItAskOrOpen() throws {
        let opened = Box()
        world.permission = .denied
        let monitor = world.monitor()
        monitor.step()
        let service = try bridge(.full, monitor) { opened.count += 1 }
        func afterAWhile() -> [Int] {
            let done = expectation(description: "a while")
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { done.fulfill() }
            wait(for: [done], timeout: 5)
            return [world.accessRequests, opened.count]
        }
        XCTAssertNil(code(send(.wirelessState, to: service)))
        XCTAssertNil(code(send(.wirelessRefresh, to: service)))
        XCTAssertEqual(afterAWhile(), [0, 0])
        XCTAssertNil(code(send(.wirelessOpenSettings, to: service)))
        XCTAssertEqual(afterAWhile(), [0, 1])
        XCTAssertNil(code(send(.wirelessAskForAccess, to: service)))
        XCTAssertEqual(afterAWhile(), [1, 1])
        XCTAssertTrue(world.log.contains(.accessRequested(granted: false)))
        // Nothing to ask for: it is there already, or there is no such keyboard.
        for change in [{ $0.permission = .granted }, { $0.place = .absent }] as [(FakeWorld) -> Void] {
            let world = FakeWorld()
            change(world)
            let monitor = world.monitor()
            monitor.step()
            XCTAssertNil(code(send(.wirelessAskForAccess, to: try bridge(.full, monitor))))
            _ = afterAWhile()
            XCTAssertEqual(world.accessRequests, 0)
        }
        for method in AppMethod.allCases {
            XCTAssertEqual(code(send(method, ["value": 1], to: service)), "invalid_params", method.rawValue)
        }
    }

    /// What a check is let in to, and the code it gets there. The language is not the keyboard's
    /// business, and a check has nowhere to save it; here it is called without one.
    private static let answered: [AppMethod: String?] = [
        .wirelessState: nil as String?, .labState: nil as String?, .setLanguage: "invalid_params", .appState: nil as String?,
        .pageBusy: "invalid_params",
    ]
    /// Not let in to either, but it is not for want of a reader.
    private static let withoutReader: [AppMethod: String?] = [
        .saveSetup: "invalid_params", .reopenApp: nil as String?, .labSetWrites: "invalid_params", .labRun: "invalid_params",
        .receiverLighting: "invalid_params", .labSetBluetoothWrites: "invalid_params", .labBluetoothRun: "invalid_params",
        .labSetBluetoothLighting: "invalid_params", .bluetoothLighting: "invalid_params", .labSetShown: "invalid_params",
        .appState: nil as String?, .appSetMenuBar: "invalid_params", .appSetOpenAtLogin: "invalid_params",
    ]

    /// A check gets the state, which says that there is no reader, and none of the rest.
    func testACheckCanOnlyLook() throws {
        let service = try bridge(.readOnly, nil, settings: { XCTFail("opened the settings") }, reopen: { XCTFail("quit the app") })
        for method in AppMethod.allCases {
            XCTAssertEqual(code(send(method, to: service)), Self.answered[method, default: "read_only"], method.rawValue)
        }
        guard case .success(let json) = send(.wirelessState, to: service) else { return XCTFail("no state") }
        XCTAssertEqual(json, #"{"access":"off","battery":null,"bluetoothLighting":{"changes":[],"isOn":false,"isWritable":false,"known":null,"last":null,"state":"none"},"config":null,"isReading":false,"isSeen":false,"isWritable":false,"isWriteOn":false,"lastRead":"none","link":null}"#)
        // And were it let in: there is nothing behind it.
        let open = try bridge(.full, nil) { XCTFail("opened the settings") }
        for method in AppMethod.allCases where Self.answered[method] == nil {
            XCTAssertEqual(code(send(method, to: open)), Self.withoutReader[method, default: "no_wireless_reader"], method.rawValue)
        }
        XCTAssertEqual(Set(AppMethod.allCases.map(\.rawValue)).intersection(Controller.Method.allCases.map(\.rawValue)), [], "one name, one meaning")
    }

    func testClosingTheBridgeEndsTheReading() throws {
        let monitor = world.monitor()
        let closed = expectation(description: "closed")
        try bridge(.full, monitor).close { closed.fulfill() }
        wait(for: [closed], timeout: 5)
        world.pass(10, monitor)
        XCTAssertEqual(world.opened, 0)
    }

    // MARK: The log

    func testLogStaysSmallAndKeepsTheNewest() throws {
        let folder = try TemporaryFolder()
        let log = WirelessLog(directory: folder.url.appendingPathComponent("new"), maxBytes: 2000)
        let url = folder.url.appendingPathComponent("new/wireless.log")
        for number in 0..<500 {
            log.append(.requested(.battery, status: Int32(number)), at: Date(timeIntervalSince1970: Double(number)))
            XCTAssertLessThanOrEqual(try Data(contentsOf: url).count, 2000)
        }
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertGreaterThan(lines.count, 5)
        XCTAssertTrue(lines.allSatisfy { $0.contains("  asked for battery: ") }, "whole lines only")
        XCTAssertTrue(try XCTUnwrap(lines.last).hasSuffix("0x000001F3"))
        XCTAssertEqual(WirelessLog.maxBytes, 262_144)
    }

    func testLogLines() throws {
        let battery = try XCTUnwrap(WirelessBattery(WirelessFixture.battery(87, 0x11)))
        for (entry, text) in [
            (.started, "reader started"), (.presence(.bluetooth), "keyboard: bluetooth"), (.access(.denied), "access: denied"),
            (.accessRequested(granted: false), "access asked for by the user, macOS returned false"),
            (.readStarted(.activityEnded), "read: activity ended"), (.requested(.config, status: 0), "asked for config: kIOReturnSuccess 0x00000000"),
            (.battery(battery, latency: 0.0154), "battery after 15 ms: percent 87, flags 0x11"),
            (.config(packets: [0, 1, 5], latency: 0.02), "config, first packet after 20 ms: packets 0 1 5"),
            (.noReply(.battery), "no reply to battery"), (.postponed(.config), "did not ask for config: keys in use"),
            (.asleep, "nothing answered: asleep or out of range"),
            (.notOpened(.refused(Int32(bitPattern: 0xE000_02E2))), "not opened: kIOReturnNotPermitted 0xE00002E2"),
        ] as [(WirelessLogEntry, String)] { XCTAssertEqual(entry.text, text) }
    }
}
