import Foundation
import Hi75Core

/// How the keyboard is connected, as far as the I/O registry tells. The 2.4G receiver is there whether
/// or not the keyboard uses it, so it comes last, and `receiver` says nothing about the keyboard.
public enum WirelessPresence: String, Sendable {
    case wired, bluetooth, receiver, absent

    /// By the devices that are listed.
    public init(isWired: Bool, isBluetooth: Bool, isReceiver: Bool) {
        self = isWired ? .wired : isBluetooth ? .bluetooth : isReceiver ? .receiver : .absent
    }

    var isWireless: Bool { self == .bluetooth || self == .receiver }
}

/// Why a read is made; there is no other reason, in particular no timer. The census, which the user
/// starts, is told apart in the log.
public enum WirelessReadReason: String, CaseIterable, Sendable {
    case firstSeen = "first seen"
    case activityEnded = "activity ended"
    case user = "asked by the user"
}

public enum WirelessOpenFailure: Error, Equatable, Sendable {
    case notGranted, noDevice
    case refused(Int32)
}

/// The way to the system and the device. Only the three whose names begin with `with` open anything.
public protocol WirelessLink: Sendable {
    /// From the I/O registry.
    func presence() -> WirelessPresence
    /// Asks nobody; see `requestAccess`.
    func access() -> WirelessAccess
    /// Makes macOS ask the user. Only ever after a click.
    func requestAccess() -> Bool
    /// Opens the Bluetooth keyboard, calls `body`, and closes it again.
    func withChannel<T>(_ body: (WirelessChannel) -> T) -> Result<T, WirelessOpenFailure>
    /// The same with the 2.4G receiver, which can be written to.
    func withReceiver<T>(_ body: (ReceiverChannel) -> T) -> Result<T, WirelessOpenFailure>
    /// The Bluetooth keyboard once more, to be written to. For what `BluetoothOrder` lists alone.
    func withBluetoothWriter<T>(_ body: (BluetoothWriteChannel) -> T) -> Result<T, WirelessOpenFailure>
}

/// What macOS says about all keyboards together. Never which key.
public protocol KeyActivity: Sendable {
    func secondsSinceLastKeyEvent() -> TimeInterval
    func isAnyKeyDown() -> Bool
}

/// What the page gets. "No value" is `null`.
public struct WirelessStateReply: Codable, Equatable, Sendable {
    public struct Battery: Codable, Equatable, Sendable {
        /// The raw byte.
        public let percent: Int
        public let isOnUSBPower: Bool
        public let readAt: String
        /// The last read asked for it and did not get it, or there can be no more reads.
        public let isOld: Bool
    }

    /// Raw bytes. Nil when the byte was not among the packets of this one read.
    public struct Config: Codable, Equatable, Sendable {
        init(_ config: PartialWirelessConfig, readAt: String, isOld: Bool) {
            (effectId, gameFlag, osMode) = (config.effectID, config.gameFlag, config.osMode)
            (sleepTimer, knobMode, debounce) = (config.sleepTimer, config.knobMode, config.debounce)
            slot = config.currentSlot.map { .init(brightness: $0.brightness, speed: $0.speed, color: $0.color) }
            (self.readAt, self.isOld) = (readAt, isOld)
        }

        public struct Slot: Codable, Equatable, Sendable {
            public let brightness: Int
            public let speed: Int
            public let color: Int
        }

        @Nullable public var effectId: Int?
        @Nullable public var gameFlag: Int?
        @Nullable public var osMode: Int?
        @Nullable public var sleepTimer: Int?
        @Nullable public var knobMode: Int?
        @Nullable public var debounce: Int?
        /// Of the effect above.
        @Nullable public var slot: Slot?
        public let readAt: String
        public let isOld: Bool
    }

    public enum LastRead: String, Codable, Sendable {
        case none, answered
        case noAnswer = "no_answer"
        case failed
    }

    public enum Link: String, Codable, Sendable { case bluetooth, receiver }

    /// Whether the keyboard is listed over Bluetooth or the 2.4G receiver is plugged in, and the cable
    /// is not.
    public let isSeen: Bool
    /// Which of the two.
    @Nullable public var link: Link?
    /// The owner allowed writing over the receiver.
    public let isWriteOn: Bool
    /// The lighting can be changed now: allowed, over the receiver, and the last read came whole.
    public let isWritable: Bool
    /// See `WirelessAccess.name`.
    public let access: String
    /// A read is running, or waits until the keys are quiet.
    public let isReading: Bool
    public let lastRead: LastRead
    @Nullable public var battery: Battery?
    @Nullable public var config: Config?
    public let bluetoothLighting: BluetoothLightingReply

    /// When there is no reader, as in a check.
    static let off = WirelessStateReply(
        isSeen: false, link: nil, isWriteOn: false, isWritable: false, access: "off", isReading: false, lastRead: .none, battery: nil,
        config: nil, bluetoothLighting: .off)
}

/// Reads the keyboard over Bluetooth or the 2.4G receiver now and then, and keeps the result for the
/// page. Also gives `ReceiverWriter` and `BluetoothWriter` their turn, on the same queue, so that
/// nothing overlaps.
///
/// It reads when the keyboard is first seen, when typing has ended, and when the user asks; always
/// with the keys at rest and the cable out, and with the window in view or the item in the menu bar.
/// For the item alone it reads the battery and nothing else when the keyboard is first seen, and that at
/// most every half hour; the settings are read when the menu opens. It never reads by the clock: whether a request keeps the keyboard from going to sleep is not known. The census is the one exception: the
/// user starts it, it then reads again and again for 90 seconds at most, and goes on in a hidden window.
///
/// `tick` looks at the system only, so calling it often costs the keyboard nothing. It does cost the
/// Mac something, so it is called often only while something is pending; see `Pace`.
public final class WirelessMonitor: @unchecked Sendable {
    /// How often `tick` is called. A read or a write that somebody asked for starts as soon as it ever
    /// did: whatever makes something pending ticks, or changes the pace, at once. A read that nobody
    /// asked for, because the keyboard was plugged in or the typing ended, may start up to one slow
    /// interval later than the rules of `tick` would allow.
    enum Pace: CaseIterable {
        /// Nobody can see the page and there is no item in the menu bar, or the app is closing.
        case none
        /// There is only the item. It says whether the battery is low, and nobody waits for that.
        case item
        case slow, fast

        var interval: TimeInterval? {
            switch self {
            case .none: nil
            case .item: 10
            case .slow: 2
            case .fast: 0.5
            }
        }

        /// How much later than that a tick may come, so that macOS can wake for several things at once.
        var leeway: TimeInterval { (interval ?? 0) / 5 }
    }

    /// Who would notice what is found.
    enum Watcher: CaseIterable { case window, item, nobody }

    /// The one place that decides it. A new flag that makes something pending belongs in here.
    static func pace(for state: State, hasCensus: Bool) -> Pace {
        guard state.watcher != .nobody else { return .none }
        // The Mac of somebody who never gives the permission stays like this. The first read is due then
        // and cannot be made, and whether the permission has come is looked at every `accessInterval`
        // only. The button that asks for it ticks at once.
        let isReadable = state.access == .granted
        let isPending = state.isAskedFor || state.waitsForTheMenu || state.isReading || state.writes > 0 || hasCensus
        // For the item alone no first read is worth a closer look: it waits for a look with the keys at rest.
        guard state.watcher == .window else { return isPending ? .fast : .item }
        return isPending || (state.isFirstReadDue && isReadable) ? .fast : .slow
    }

    /// How often to see whether the permission has come.
    static let accessInterval: TimeInterval = 2
    /// How long the keys have to be at rest.
    static let quietTime: TimeInterval = 1
    /// From the end of one read to the next one nobody asked for.
    static let automaticInterval: TimeInterval = 5
    /// The same when the user asks.
    static let manualInterval: TimeInterval = 0.5
    /// How old the settings may be when the menu opens. Somebody who opens it twice in a row gets one read.
    static let menuGrace: TimeInterval = 5
    /// With the item alone, from one attempt to read the battery to the next one nobody asked for, whatever came of it.
    static let batteryInterval: TimeInterval = 30 * 60

    struct Reading<Value> {
        var value: Value
        var date: Date
        var isOld = false
    }

    struct State {
        var isVisible = false
        /// There is an item in the menu bar, and a display to see it on.
        var hasItem = false
        var isStopped = false
        var presence: WirelessPresence?
        var access: WirelessAccess?
        var isFirstReadDue = false
        /// The keyboard was just seen, and its battery was asked for long ago or never. For the item alone.
        var isBatteryDue = false
        var isMenuOpen = false
        /// The settings have to be read after this for the menu that is open, or was the last one.
        var freshSince: TimeInterval?
        /// The read for the open menu was made, whatever came of it.
        var isMenuReadOver = false
        /// The end of the last read that brought settings, by the clock of `uptime`. Forgotten with a write.
        var settingsReadAt: TimeInterval?
        var isAskedFor = false
        var isReading = false
        /// Writes that were accepted and are not over.
        var writes = 0
        var lastRead = WirelessStateReply.LastRead.none
        var battery: Reading<WirelessBattery>?
        var config: Reading<PartialWirelessConfig>?
        /// The latest read over the receiver, and its block if it came whole.
        var receiverRead: LabStateReply.Read?
        var receiverBlock: ReceiverBlock?

        var isFresh: Bool { settingsReadAt.flatMap { at in freshSince.map { at >= $0 } } ?? false }
        /// A read for the open menu is due. Whatever keeps it waiting, the menu is told that it is coming.
        var waitsForTheMenu: Bool {
            isMenuOpen && !isStopped && !isFresh && !isMenuReadOver && presence?.isWireless == true && access == .granted
        }

        var watcher: Watcher { isStopped ? .nobody : isVisible ? .window : hasItem ? .item : .nobody }
    }

    /// What the item in the menu bar and an open menu are drawn from. They are told when it changes.
    private struct Glance: Equatable {
        let presence: WirelessPresence?
        let access: WirelessAccess?
        let battery: Date?
        let isBatteryOld: Bool?
        /// See `ItemLook`: what is beside the item goes when its time has come.
        let isBatteryRecent: Bool?
        let config: Date?
        let isConfigOld: Bool?
        let isWhole: Bool
        let isPending: Bool
        let settingsReadAt: TimeInterval?
        let lastRead: WirelessStateReply.LastRead

        init(_ state: State, at now: Date) {
            (presence, access, lastRead) = (state.presence, state.access, state.lastRead)
            (battery, isBatteryOld) = (state.battery?.date, state.battery?.isOld)
            isBatteryRecent = state.battery.map { ItemLook.isRecent($0.date, at: now) }
            (config, isConfigOld) = (state.config?.date, state.config?.isOld)
            isWhole = state.receiverBlock != nil
            isPending = state.isReading || state.isAskedFor || state.waitsForTheMenu || state.writes > 0
            settingsReadAt = state.settingsReadAt
        }
    }

    private let link: WirelessLink
    /// Nil: nothing can be written.
    private let desk: ReceiverDesk?
    private let keys: KeyActivity
    private let log: (WirelessLogEntry, Date) -> Void
    private let uptime: () -> TimeInterval
    private let date: () -> Date
    private let chance: () -> Double
    /// `tick` runs on this queue only, and with it everything that touches the keyboard.
    let queue = DispatchQueue(label: "local.hi75c.pro.wireless", qos: .utility)
    private let lock = NSLock()
    /// Touched only under `lock`.
    private var state = State()
    /// Touched only under `lock`. The census that is running or waits for its turn. Not in `State`, which
    /// begins anew with every change of the connection.
    private var census: (done: Int, isStopAsked: Bool)?
    /// Touched only on `queue`. Not forgotten when the keyboard goes away, so that a shaky connection
    /// does not make for more reads.
    private var lastStart: TimeInterval?
    private var lastEnd: TimeInterval?
    private var lastAccessCheck: TimeInterval?
    /// Touched only on `queue`. Nil whenever the receiver was seen to be gone, or could not be opened.
    private var connection: ReceiverConnection?
    /// Touched only on `queue`. The last reading of the battery, which with the item alone outlives the
    /// keyboard's going to sleep: over the same link it is shown, as an old one, when the keyboard is back.
    private var lastBattery: (reading: Reading<WirelessBattery>, link: WirelessPresence)?
    /// Touched only on `queue`. When the battery was last asked for over each link, answered or not.
    private var batteryAskedAt: [WirelessPresence: Date] = [:]
    /// Touched only on `queue`. What the log was last told.
    private var notedAccess: WirelessAccess?
    /// So that the log says once, not at every tick, that a read waits for the keys.
    private var isWaitNoted = false
    private var timer: DispatchSourceTimer?
    /// Touched only on `queue`. That of `timer`.
    private(set) var pace = Pace.none
    private let hasTimer: Bool
    /// Touched only on `queue`, both of them.
    private var onChange: (@Sendable () -> Void)?
    private var told: Glance?

    /// Without a timer somebody else has to call `tick`; for tests.
    public init(
        link: WirelessLink, desk: ReceiverDesk?, keys: KeyActivity, log: @escaping (WirelessLogEntry, Date) -> Void, hasTimer: Bool = true,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, date: @escaping () -> Date = { Date() },
        chance: @escaping () -> Double = { .random(in: 0...1) }
    ) {
        self.link = link
        self.desk = desk
        self.keys = keys
        self.log = log
        self.hasTimer = hasTimer
        self.uptime = uptime
        self.date = date
        self.chance = chance
        note(.started)
    }

    // MARK: From the app and the page; any thread

    /// Whether somebody can see the page. Nothing is looked at or read while nobody can, unless there is
    /// the item.
    public func setVisible(_ isVisible: Bool) {
        lock.withLock { state.isVisible = isVisible }
        updateTimer()
    }

    /// Whether there is an item in the menu bar, and a display to see it on.
    public func setHasItem(_ hasItem: Bool) {
        lock.withLock { state.hasItem = hasItem }
        updateTimer()
    }

    /// `onChange` is called on a queue, whenever something the item or its menu shows is another than before.
    public func observe(_ onChange: (@Sendable () -> Void)?) {
        queue.async { [self] in (self.onChange, told) = (onChange, nil) }
    }

    /// The menu opens, or is open and has to ask again. Looks at once, and reads the settings unless that was
    /// done a moment ago with no key used since. `completion` is called when that is over, or cannot begin
    /// yet; then `menuSnapshot` says that it is still reading, and `observe` tells when that has changed.
    func menuOpened(isAgain: Bool, completion: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            tick()
            let since = isAgain || isKeyUsedSinceLastRead() ? uptime() : uptime() - Self.menuGrace
            lock.withLock { (state.isMenuOpen, state.isMenuReadOver, state.freshSince) = (true, false, since) }
            tick()
            completion()
        }
    }

    /// Nothing is read for it any more.
    func menuClosed() {
        queue.async { [self] in
            lock.withLock { state.isMenuOpen = false }
            keepPace()
        }
    }

    /// `age`: how long ago the settings were read for the menu that is open; nil: they were not.
    func menuSnapshot() -> (state: WirelessStateReply, age: TimeInterval?) {
        let readAt = lock.withLock { state.isFresh ? state.settingsReadAt : nil }
        return (snapshot(), readAt.map { uptime() - $0 })
    }

    /// No read starts after this.
    public func stop() {
        lock.withLock { state.isStopped = true }
        updateTimer()
    }

    private func updateTimer() { queue.async { self.keepPace() } }

    /// Brings the one timer to the pace that fits now. After every tick, and after whatever else makes
    /// something pending or ends it.
    private func keepPace() {
        dispatchPrecondition(condition: .onQueue(queue))
        let (state, hasCensus) = lock.withLock { (self.state, census != nil) }
        if let onChange {
            let glance = Glance(state, at: date())
            if told != glance {
                told = glance
                onChange()
            }
        }
        let wanted = Self.pace(for: state, hasCensus: hasCensus)
        guard wanted != pace else { return }
        pace = wanted
        guard hasTimer else { return }
        guard let interval = wanted.interval else {
            timer?.cancel()
            timer = nil
            return
        }
        let isNew = timer == nil
        let source = timer ?? DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + (isNew ? 0 : interval), repeating: interval, leeway: .milliseconds(Int(wanted.leeway * 1000)))
        guard isNew else { return }
        source.setEventHandler { [weak self] in self?.tick() }
        source.activate()
        timer = source
    }

    public func snapshot() -> WirelessStateReply {
        let state = lock.withLock { self.state }
        let isWriteOn = desk?.setting.allowsReceiverWrites ?? false
        return WirelessStateReply(
            isSeen: state.presence?.isWireless ?? false,
            link: state.presence == .bluetooth ? .bluetooth : state.presence == .receiver ? .receiver : nil,
            isWriteOn: isWriteOn, isWritable: isWriteOn && state.presence == .receiver && state.receiverBlock != nil,
            access: (state.access ?? .notDetermined).name,
            isReading: state.isReading || state.isAskedFor || state.waitsForTheMenu || state.writes > 0, lastRead: state.lastRead,
            battery: state.battery.map {
                .init(percent: Int($0.value.percent), isOnUSBPower: $0.value.isOnUSBPower, readAt: $0.date.ISO8601Format(), isOld: $0.isOld)
            },
            config: state.config.map { .init($0.value, readAt: $0.date.ISO8601Format(), isOld: $0.isOld) },
            bluetoothLighting: desk?.bluetooth.lightingReply(situation(state.presence, state.access)) ?? .off)
    }

    private func situation(_ presence: WirelessPresence?, _ access: WirelessAccess?) -> BluetoothSituation {
        BluetoothSituation(presence: presence, access: access, now: moment(), lastKeyAt: lastKeyAt())
    }

    /// The user pressed the button that reads again.
    public func refresh() {
        lock.withLock {
            guard state.presence?.isWireless == true, state.access == .granted else { return }
            state.isAskedFor = true
        }
        queue.async { self.tick() }
    }

    /// The user pressed the button that asks for the permission. The one way there from the page.
    public func askForAccess() {
        guard lock.withLock({ state.presence?.isWireless == true && state.access != .granted }) else { return }
        // Off every queue of this app: the call may wait for the user.
        DispatchQueue.global().async { [self] in
            note(.accessRequested(granted: link.requestAccess()))
            queue.async { [self] in
                lastAccessCheck = nil
                tick()
            }
        }
    }

    // MARK: On `queue`

    func tick() {
        dispatchPrecondition(condition: .onQueue(queue))
        defer { keepPace() }
        guard lock.withLock({ state.watcher }) != .nobody, updatePresence().isWireless else { return }
        if lock.withLock({ state.access }) != .granted {
            if let last = lastAccessCheck, uptime() - last < Self.accessInterval { return }
            guard updateAccess() == .granted else { return }
        }
        if lock.withLock({ state.isAskedFor }), !isWaitNoted, !isQuiet() {
            isWaitNoted = true
            note(.postponed(.battery))
        }
        guard let (reason, isBatteryOnly) = dueRead(), !keys.isAnyKeyDown(), updateAccess() == .granted else { return }
        isWaitNoted = false
        read(reason, isBatteryOnly: isBatteryOnly)
    }

    /// `wasHeld`: see `BluetoothDesk.hasLooked`.
    @discardableResult
    private func updatePresence(wasHeld: Bool = false) -> WirelessPresence {
        let presence = link.presence()
        desk?.bluetooth.hasLooked(presence, at: moment(), wasHeld: wasHeld)
        guard lock.withLock({ state.presence }) != presence else { return presence }
        note(.presence(presence))
        lastAccessCheck = nil
        connection = nil
        lock.withLock {
            // What was read may be of another keyboard, or no longer true, when one comes back.
            state = State(
                isVisible: state.isVisible, hasItem: state.hasItem, isStopped: state.isStopped, presence: presence, isMenuOpen: state.isMenuOpen,
                freshSince: state.freshSince, writes: state.writes)
            state.isFirstReadDue = presence.isWireless
            // By the clock on the wall: the other one stands still while the Mac sleeps.
            let wasAsked = batteryAskedAt[presence].map { abs(date().timeIntervalSince($0)) < Self.batteryInterval } ?? false
            state.isBatteryDue = presence.isWireless && !wasAsked
            if state.watcher == .item, let last = lastBattery, last.link == presence {
                var reading = last.reading
                reading.isOld = true
                state.battery = reading
            }
        }
        return presence
    }

    private func updateAccess() -> WirelessAccess {
        let access = link.access()
        lastAccessCheck = uptime()
        if access != .granted {
            connection = nil
            desk?.bluetooth.hasDisconnected()
        }
        if lock.withLock({ state.access }) != access {
            // Known anew after every change of the connection. That is news only once.
            if access != notedAccess || !isQuietAboutRoutine() { note(.access(access)) }
            notedAccess = access
        }
        lock.withLock {
            state.access = access
            guard access != .granted else { return }
            state.isAskedFor = false
            state.receiverBlock = nil
            state.battery?.isOld = true
            state.config?.isOld = true
        }
        return access
    }

    private func moment() -> Moment { Moment(date: date(), uptime: uptime()) }

    /// By the clock of `uptime`.
    private func lastKeyAt() -> TimeInterval { uptime() - keys.secondsSinceLastKeyEvent() }

    private var rest: WirelessRest { WirelessRest(now: uptime, isQuiet: isQuiet, isAnyKeyDown: keys.isAnyKeyDown) }

    private func isQuiet() -> Bool { keys.secondsSinceLastKeyEvent() >= Self.quietTime && !keys.isAnyKeyDown() }

    /// A key was used since the last read: what it changed on the keyboard itself is not known here.
    private func isKeyUsedSinceLastRead() -> Bool {
        // Before the last read the keys were at rest for `quietTime`, so a key event later than half
        // of that before its start is a new one.
        lastStart.map { lastKeyAt() > $0 - Self.quietTime / 2 } ?? true
    }

    /// Without the keys that may be down: looking at all of them is left for last.
    private func dueRead() -> (reason: WirelessReadReason, isBatteryOnly: Bool)? {
        let now = uptime()
        let idle = keys.secondsSinceLastKeyEvent()
        guard idle >= Self.quietTime else { return nil }
        let sinceLast = lastEnd.map { now - $0 } ?? .infinity
        let state = lock.withLock { self.state }
        if state.isAskedFor || state.waitsForTheMenu { return sinceLast >= Self.manualInterval ? (.user, false) : nil }
        guard sinceLast >= Self.automaticInterval else { return nil }
        // For the item alone a read of everything would be made each time the keyboard wakes, and after
        // every pause in the typing, all day.
        guard state.watcher == .window else { return state.isBatteryDue ? (.firstSeen, true) : nil }
        if state.isFirstReadDue { return (.firstSeen, false) }
        return lastStart != nil && isKeyUsedSinceLastRead() ? (.activityEnded, false) : nil
    }

    private func read(_ reason: WirelessReadReason, isBatteryOnly: Bool) {
        lock.withLock { state.isReading = true }
        defer { lock.withLock { state.isReading = false } }
        let start = uptime()
        note(.readStarted(reason))
        let isReceiver = lock.withLock { state.presence } == .receiver
        let result = isReceiver
            ? link.withReceiver { WirelessReading.take(from: $0, over: connection(of: $0), rest: rest, isBatteryOnly: isBatteryOnly, log: note) }
            : link.withChannel { WirelessReading.take(from: $0, over: nil, rest: rest, isBatteryOnly: isBatteryOnly, log: note) }
        if case .failure = result {
            connection = nil
            desk?.bluetooth.hasDisconnected()
        }
        if case .success(let reading) = result {
            if let read = reading.bluetooth { desk?.bluetooth.hasRead(read) }
            if reading.requested.isEmpty { return } // a key came first: still due
        }
        lastStart = start
        lastEnd = uptime()
        if let link = lock.withLock({ state.presence }) {
            batteryAskedAt[link] = date()
            if case .success(let reading) = result, let battery = reading.battery { lastBattery = (Reading(value: battery, date: date()), link) }
        }
        if isBatteryOnly { return endBatteryRead(result) }
        // A key came between the requests, and the first got no answer: that says nothing yet.
        if case .success(let reading) = result, !reading.isAnswered, !reading.requested.contains(.config) { return }
        let readAt = date()
        switch result {
        case .failure(let failure): note(.notOpened(failure))
        case .success(let reading): if !reading.isAnswered { note(.asleep) }
        }
        lock.withLock {
            state.isFirstReadDue = false
            state.isBatteryDue = false
            state.isAskedFor = false
            switch result {
            case .failure: state.isMenuReadOver = true
            case .success(let reading):
                if reading.requested.contains(.config) { state.isMenuReadOver = true }
                if reading.config != nil { state.settingsReadAt = lastEnd }
            }
            switch result {
            case .failure:
                state.lastRead = .failed
                state.battery?.isOld = true
                state.config?.isOld = true
                state.receiverBlock = nil
            case .success(let reading):
                state.lastRead = reading.isAnswered ? .answered : .noAnswer
                if let battery = reading.battery {
                    state.battery = Reading(value: battery, date: readAt)
                } else {
                    state.battery?.isOld = true
                }
                if let config = reading.config, config.holdsSettings {
                    state.config = Reading(value: config, date: readAt)
                } else if reading.requested.contains(.config) {
                    state.config?.isOld = true
                }
                if let read = reading.receiver, reading.requested.contains(.config) {
                    state.receiverRead = .init(attempts: read.attempts, isComplete: read.block != nil, readAt: readAt.ISO8601Format())
                    state.receiverBlock = read.block
                }
            }
        }
    }

    /// Once for each time the keyboard is seen, whatever came of it. All of the settings are as unknown as before.
    private func endBatteryRead(_ result: Result<WirelessReading, WirelessOpenFailure>) {
        let readAt = date()
        if case .failure(let failure) = result { note(.notOpened(failure)) }
        lock.withLock {
            state.isBatteryDue = false
            guard case .success(let reading) = result else { return }
            if let battery = reading.battery { state.battery = Reading(value: battery, date: readAt) } else { state.lastRead = .noAnswer }
        }
    }

    // MARK: Writing over the receiver

    /// The connection an open receiver belongs to: the one there was, or a new one.
    private func connection(of channel: ReceiverChannel) -> ReceiverConnection {
        let current = ReceiverConnection.of(channel, known: connection)
        connection = current
        return current
    }

    func setReceiverWrites(_ isOn: Bool) throws {
        guard let desk else { throw BridgeFailure.noReader }
        try desk.setting.setReceiverWrites(isOn)
    }

    /// Shows the Lab tab, or hides it. Sends nothing.
    func setShowsLab(_ isOn: Bool) throws {
        guard let desk else { throw BridgeFailure.noReader }
        try desk.setting.setShowsLab(isOn)
    }

    func labState() -> LabStateReply {
        guard let desk else { return .off }
        let (state, census) = lock.withLock { (self.state, self.census) }
        let censusState = CensusStateReply(
            isEnabled: state.presence == .bluetooth && state.access == .granted && census == nil && !state.isStopped,
            running: census.map { .init(done: $0.done, wanted: BluetoothCensus.Timing.reads) }, last: desk.census.last)
        return desk.state(
            presence: state.presence, isBusy: state.writes > 0, census: censusState,
            bluetooth: desk.bluetooth.state(situation(state.presence, state.access), isBusy: state.writes > 0 || census != nil || state.isStopped, isWriting: state.writes > 0), read: state.receiverRead,
            block: state.receiverBlock)
    }

    /// Does the job as soon as no read is on its way. `completion` is called once, with what went wrong.
    func perform(_ job: ReceiverJob, completion: @escaping @Sendable (Error?) -> Void) {
        take(completion) { [self] in write(job, $0) }
    }

    /// Runs one of the two experiments over Bluetooth. `shown`: the block the owner saw and said yes to.
    func runOverBluetooth(_ experiment: BluetoothExperiment, shown: String, completion: @escaping @Sendable (Error?) -> Void) {
        take(completion) { [self] in write(experiment, shown: shown, $0) }
    }

    private func take(_ completion: @escaping @Sendable (Error?) -> Void, _ work: @escaping @Sendable (ReceiverDesk) -> Error?) {
        guard let desk else { return completion(BridgeFailure.noReader) }
        let isAccepted = lock.withLock {
            guard !state.isStopped else { return false }
            state.writes += 1
            state.settingsReadAt = nil
            return true
        }
        guard isAccepted else { return completion(BridgeFailure.closing) }
        queue.async { [self] in
            let error = work(desk)
            lock.withLock { state.writes -= 1 }
            keepPace() // what the write did is read back, mostly
            completion(error)
        }
    }

    /// Calls `completion` once the writes accepted so far are over; at once if there are none.
    /// No more are accepted after `stop`.
    func whenNothingIsWritten(_ completion: @escaping @Sendable () -> Void) {
        guard lock.withLock({ state.writes > 0 }) else { return completion() }
        queue.async(execute: completion)
    }

    private func write(_ job: ReceiverJob, _ desk: ReceiverDesk) -> Error? {
        // Looked at anew: the cable may have come in since the last tick.
        if let refusal = desk.refusal(of: job, on: updatePresence()) { return refusal }
        guard updateAccess() == .granted else { return ReceiverRefusal.noAccess }
        let start = uptime()
        let result = link.withReceiver { channel in
            let writer = ReceiverWriter(
                channel: channel, connection: connection(of: channel), rest: rest,
                notBefore: (lastEnd ?? -.infinity) + ReceiverRead.Timing.apart, editing: desk.editing, journal: desk.journal, date: date,
                log: note)
            return desk.perform(job, with: writer)
        }
        lastStart = start
        lastEnd = uptime()
        switch result {
        case .failure(let failure):
            connection = nil
            note(.notOpened(failure))
            return ReceiverRefusal.notOpened
        case .success(let end):
            let readAt = date()
            lock.withLock {
                state.receiverBlock = end.block
                if let block = end.block {
                    state.settingsReadAt = lastEnd
                    state.config = Reading(value: PartialWirelessConfig(block), date: readAt)
                    state.lastRead = .answered
                } else {
                    state.config?.isOld = true
                    state.isFirstReadDue = true // to find out what it is now
                }
            }
            return end.error
        }
    }

    // MARK: Over Bluetooth

    /// Allowed only on Bluetooth, and forbidden anywhere.
    func setBluetoothWrites(_ isOn: Bool) throws {
        guard let desk else { throw BridgeFailure.noReader }
        guard !isOn || lock.withLock({ state.presence }) == .bluetooth else { throw BluetoothRefusal.notOnBluetooth }
        try desk.setting.setBluetoothWrites(isOn)
    }

    private func write(_ experiment: BluetoothExperiment, shown: String, _ desk: ReceiverDesk) -> Error? {
        // Looked at anew: the cable may have come in since the last tick.
        let presence = updatePresence()
        let access = updateAccess()
        let target: BluetoothTarget
        do { target = try desk.bluetooth.target(for: experiment, shown: shown, situation(presence, access)) } catch { return error }
        return write(desk) { channel, notBefore in
            desk.bluetooth.perform(
                experiment, target, over: channel, rest: rest, lastKeyAt: lastKeyAt, notBefore: notBefore, date: date, log: note)
        }
    }

    /// Allowed only on Bluetooth, and forbidden anywhere.
    func setBluetoothLighting(_ isOn: Bool) throws {
        guard let desk else { throw BridgeFailure.noReader }
        guard !isOn || lock.withLock({ state.presence }) == .bluetooth else { throw BluetoothRefusal.notOnBluetooth }
        try desk.setting.setBluetoothLighting(isOn)
    }

    /// Changes the lighting over Bluetooth. `snapshot` says how it went; an error means that nothing was sent.
    func lightOverBluetooth(_ change: ReceiverEditing.Lighting, completion: @escaping @Sendable (Error?) -> Void) {
        take(completion) { [self] in write(change, $0) }
    }

    /// Lets the lighting go on from a whole read that nothing explains. Sends nothing.
    func reviewBluetoothLighting() throws {
        guard let desk else { throw BridgeFailure.noReader }
        try desk.bluetooth.review(note)
    }

    private func write(_ change: ReceiverEditing.Lighting, _ desk: ReceiverDesk) -> Error? {
        let presence = updatePresence()
        let access = updateAccess()
        let target: BluetoothTarget
        do {
            guard let wanted = try desk.bluetooth.target(for: change, situation(presence, access)) else { return BluetoothLightingUnchanged() }
            target = wanted
        } catch { return error }
        return write(desk) { channel, notBefore in
            desk.bluetooth.change(target, over: channel, rest: rest, lastKeyAt: lastKeyAt, notBefore: notBefore, date: date, log: note)
        }
    }

    private func write(_ desk: ReceiverDesk, _ work: (BluetoothWriteChannel, _ notBefore: TimeInterval) -> Error?) -> Error? {
        let start = uptime()
        let result = link.withBluetoothWriter { channel in
            work(channel, (lastEnd ?? -.infinity) + BluetoothCensus.Timing.apart)
        }
        lastStart = start
        lastEnd = uptime()
        lock.withLock {
            state.config?.isOld = true
            state.isFirstReadDue = true
        }
        switch result {
        case .failure(let failure):
            desk.bluetooth.hasDisconnected()
            note(.notOpened(failure))
            return BluetoothRefusal.notOpened
        case .success(let error):
            // Nothing went out, and what was read over the receiver is still good: the reads right before
            // the write take as long as the desk goes without a look.
            if error != nil { updatePresence(wasHeld: true) }
            return error
        }
    }

    /// Has it begin as soon as no read is on its way; `labState` says how far it is.
    func startCensus() throws {
        guard let desk else { throw BridgeFailure.noReader }
        try lock.withLock {
            guard !state.isStopped else { throw BridgeFailure.closing }
            guard state.presence == .bluetooth else { throw CensusRefusal.notOnBluetooth.failure }
            guard state.access == .granted else { throw CensusRefusal.noAccess.failure }
            guard census == nil else { throw CensusRefusal.isRunning.failure }
            census = (0, false)
        }
        queue.async {
            self.takeCensus(desk)
            self.keepPace()
        }
    }

    /// It ends before its next request. What was read until then is kept.
    func stopCensus() { lock.withLock { census?.isStopAsked = true } }

    private func takeCensus(_ desk: ReceiverDesk) {
        lock.withLock { state.isReading = true }
        defer { lock.withLock { (state.isReading, census) = (false, nil) } }
        var taken: (reads: [[CensusReport.Sighting]], end: CensusReport.End) = ([], .notOpened)
        if let reason = reasonToStopTheCensus() { taken.end = reason } else {
            let start = uptime()
            let result = link.withChannel { channel in
                BluetoothCensus.take(
                    from: channel, rest: rest, notBefore: (lastEnd ?? -.infinity) + BluetoothCensus.Timing.apart, chance: chance,
                    reasonToStop: reasonToStopTheCensus, hasRead: { done, read in
                        desk.bluetooth.hasRead(read, over: channel.connectionID, at: moment(), lastKeyAt: lastKeyAt())
                        lock.withLock { census?.done = done }
                    }, log: note)
            }
            switch result {
            case .success(let value): taken = value
            case .failure(let failure):
                desk.bluetooth.hasDisconnected()
                note(.notOpened(failure))
            }
            lastStart = start
            lastEnd = uptime()
        }
        let report = CensusReport(taken.reads, end: taken.end, at: date(), receiver: desk.census.knownBlock())
        note(.censusEnded(report))
        desk.census.save(report)
    }

    private func reasonToStopTheCensus() -> CensusReport.End? {
        if lock.withLock({ state.isStopped || census?.isStopAsked == true }) { return .stopped }
        guard updatePresence() == .bluetooth else { return .notOnBluetooth }
        return updateAccess() == .granted ? nil : .noAccess
    }

    /// With the item alone nobody is looking, and what is ordinary would list, to the second, when the user
    /// sat down and when not, all day. The menu, a write and the census are the user's own doing.
    private func isQuietAboutRoutine() -> Bool {
        lock.withLock { state.watcher == .item && !state.waitsForTheMenu && state.writes == 0 && census == nil }
    }

    private func note(_ entry: WirelessLogEntry) {
        let now = date()
        if !entry.isRoutine || !isQuietAboutRoutine() { log(entry, now) }
        desk?.observe(entry, at: now)
    }
}
