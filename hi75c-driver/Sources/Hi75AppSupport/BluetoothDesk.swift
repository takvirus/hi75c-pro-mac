import Foundation
import Hi75Core

/// Why nothing was written over Bluetooth.
enum BluetoothRefusal: Error, CaseIterable {
    case off, notOnBluetooth, noAccess, notOpened, locked, notSaved, notYet, notGathered, notAsShown, gameMode, noBackup
    case reconnected, keysInUse, notAnswering, changed, noJournal

    var failure: BridgeFailure {
        switch self {
        case .off: return BridgeFailure(code: "bluetooth_writes_off", message: AppStrings.bluetoothWritesOff)
        case .notOnBluetooth: return BridgeFailure(code: "not_on_bluetooth", message: AppStrings.notOnBluetooth)
        case .noAccess: return BridgeFailure(code: "bluetooth_no_access", message: AppStrings.bluetoothNoAccess)
        case .notOpened: return BridgeFailure(code: "bluetooth_not_opened", message: AppStrings.bluetoothNotOpened)
        case .locked: return BridgeFailure(code: "bluetooth_locked", message: AppStrings.bluetoothLocked)
        case .notSaved: return BridgeFailure(code: "bluetooth_not_saved", message: AppStrings.bluetoothNotSaved)
        case .notYet: return BridgeFailure(code: "bluetooth_not_yet", message: AppStrings.bluetoothNotYet)
        case .notGathered: return BridgeFailure(code: "bluetooth_not_gathered", message: AppStrings.bluetoothNotGathered)
        case .notAsShown: return BridgeFailure(code: "bluetooth_not_as_shown", message: AppStrings.bluetoothNotAsShown)
        case .gameMode: return BridgeFailure(code: "bluetooth_game_mode", message: AppStrings.bluetoothGameMode)
        case .noBackup: return BridgeFailure(code: "bluetooth_no_backup", message: AppStrings.bluetoothNoBackup)
        case .reconnected: return BridgeFailure(code: "bluetooth_reconnected", message: AppStrings.bluetoothReconnected)
        case .keysInUse: return BridgeFailure(code: "bluetooth_keys_in_use", message: AppStrings.bluetoothKeysInUse)
        case .notAnswering: return BridgeFailure(code: "bluetooth_not_answering", message: AppStrings.bluetoothNotAnswering)
        case .changed: return BridgeFailure(code: "bluetooth_changed", message: AppStrings.bluetoothChanged)
        case .noJournal: return BridgeFailure(code: "bluetooth_no_journal", message: AppStrings.receiverNoJournal)
        }
    }
}

/// What the page gets about writing over Bluetooth in the Lab tab.
public struct BluetoothStateReply: Codable, Equatable, Sendable {
    /// One of the ten packets, as far as it is known.
    public struct Packet: Codable, Equatable, Sendable {
        public let index: Int
        /// The gathered reads it came in.
        public let seen: Int
        /// `bluetooth` or `carried`; nil as long as there is no block.
        @Nullable public var origin: String?
        /// Its bytes in the block; nil likewise.
        @Nullable public var payload: String?
    }

    public struct Step: Codable, Equatable, Sendable {
        public let id: BluetoothExperiment
        /// May run now.
        public let isEnabled: Bool
        /// Why it may not. Nil also while something else is under way.
        @Nullable public var refusal: BridgeFailure?
        /// The block that would be sent, two digits a byte. For showing it, and for asking for it. Nil
        /// if it may not run.
        @Nullable public var block: String?
        /// Where that is not what was read.
        public let intended: [ByteChange]
        @Nullable public var last: BluetoothRun?
    }

    public let isOnBluetooth: Bool
    public let isOn: Bool
    public let isLocked: Bool
    /// The newest outcome could not be saved, so nothing more is written in this run of the app.
    public let isUnsaved: Bool
    /// The reads that count: those of the census in the last fifteen minutes, over this connection.
    public let reads: Int
    public let packets: [Packet]
    /// Empty if there is a block to write.
    public let problems: [BluetoothProblem]
    /// The block as it was read, two digits a byte.
    @Nullable public var block: String?
    public let steps: [Step]
    public let lighting: BluetoothLightingReply

    /// When there is no reader, as in a check.
    static let off = BluetoothStateReply(
        isOnBluetooth: false, isOn: false, isLocked: false, isUnsaved: false, reads: 0,
        packets: (0..<PartialWirelessConfig.packetCount).map { .init(index: $0, seen: 0, origin: nil, payload: nil) }, problems: [], block: nil,
        steps: BluetoothExperiment.allCases.map { .init(id: $0, isEnabled: false, refusal: nil, block: nil, intended: [], last: nil) },
        lighting: .off)
}

/// What the monitor knows right now, for deciding.
struct BluetoothSituation {
    let presence: WirelessPresence?
    let access: WirelessAccess?
    let now: Moment
    let lastKeyAt: TimeInterval
}

/// Gathers what a write over Bluetooth is made of, decides whether one may be made, and remembers how
/// it went. The writing itself is `BluetoothWriter`'s, and `WirelessMonitor` opens the keyboard for it.
final class BluetoothDesk: @unchecked Sendable {
    /// Longer than two looks at the connection, and shorter than it takes to change something over the cable.
    static let longestGap: TimeInterval = 5

    private let setting: ExperimentsSetting
    private let editing: ReceiverEditing
    private let journal: ReceiverJournal
    private let store: BluetoothStore
    /// Reads the backups from the disk, so it is never asked under `lock`: the writer takes that between
    /// a packet and its echo. Replaced only by tests.
    var hasWayBack: () -> Bool { didSet { seemsToHaveWayBack = hasWayBack } }
    /// For the page only, and cheap: it asks every 2 s.
    private var seemsToHaveWayBack: () -> Bool
    private let lock = NSLock()
    /// All touched only under `lock`.
    private var memory: BluetoothMemory
    private var gathering: Result<BluetoothGathering, BluetoothLoss> = .failure(.init(kind: .noReads))
    private var carrier: Result<BluetoothCarrier, BluetoothLoss> = .failure(.init(kind: .receiverNever))
    private var lastLook: (presence: WirelessPresence, at: Moment)?
    /// An outcome is in `memory` and not in the file. Stays so until the app is opened again.
    private var isUnsaved = false
    // For the lighting, likewise under `lock`:
    private let knownStore: BluetoothKnownStore
    private var known: BluetoothKnown?
    /// The file does not say what `known` says. Tried again at every look; nothing is written until then.
    private var isKnownUnsaved = false
    /// The connection the lighting was last written over, and what was read after that.
    private var lastChange: (connectionID: UInt64?, read: WirelessReading.BluetoothConfig?, readAt: Moment)?

    init(directory: URL, setting: ExperimentsSetting, editing: ReceiverEditing, journal: ReceiverJournal) {
        self.setting = setting
        self.editing = editing
        self.journal = journal
        hasWayBack = editing.canBeUndoneOverTheCable
        seemsToHaveWayBack = editing.seemsUndoableOverTheCable
        store = BluetoothStore(directory: directory)
        memory = store.load()
        knownStore = BluetoothKnownStore(directory: directory)
        known = knownStore.load()
    }

    // MARK: What it is told

    /// At every look at how the keyboard is connected. `wasHeld`: the writer had it open over Bluetooth
    /// all the time since the last look. If both looks say Bluetooth, that time was watched, too.
    func hasLooked(_ presence: WirelessPresence, at now: Moment, wasHeld: Bool = false) {
        lock.withLock {
            if case .success(let known) = carrier {
                let isWatched = wasHeld && presence == .bluetooth && lastLook.map { $0.presence == .bluetooth && now.isAwake(since: $0.at) } == true
                let since = isWatched ? 0 : min(now.seconds(since: known.readAt), lastLook.map { now.seconds(since: $0.at) } ?? .infinity)
                if presence == .wired { carrier = .failure(.init(kind: .receiverCable)) } else if since > Self.longestGap {
                    carrier = .failure(.init(kind: .receiverUnwatched))
                }
            }
            lastLook = (presence, now)
            // Over the cable anything may be changed, and this does not see what.
            if presence == .wired { releaseByCable() }
            if presence == .wired, known != nil { keep(nil) } else if isKnownUnsaved { keep(known) }
        }
        if presence != .bluetooth { hasDisconnected() }
    }

    /// The keyboard is gone, cannot be opened or may no longer be read.
    func hasDisconnected() {
        lock.withLock {
            loseGathering(.reconnected)
            lastChange = nil
        }
    }

    /// An ordinary read over Bluetooth.
    func hasRead(_ read: WirelessReading.BluetoothConfig) { lock.withLock { compare(read) } }

    /// One read of the census.
    func hasRead(_ read: WirelessReading.BluetoothConfig, over connectionID: UInt64?, at now: Moment, lastKeyAt: TimeInterval) {
        lock.withLock {
            forget(lastKeyAt: lastKeyAt)
            compare(read)
            guard let connectionID else { return loseGathering(.reconnected) }
            var current = (try? gathering.get()).flatMap { $0.connectionID == connectionID ? $0 : nil } ?? BluetoothGathering(connectionID: connectionID)
            current.forget(at: now)
            current.add(read, at: now)
            gathering = .success(current)
        }
    }

    /// Every line of the log comes by here.
    func observe(_ entry: WirelessLogEntry, at date: Date) {
        lock.withLock {
            switch entry {
            case .block(let block):
                carrier = .success(BluetoothCarrier(block, readAt: date))
                if memory.check(block, readAt: date) { saveOutcome() }
                adopt(block, at: date)
            case .writeStarted: if known != nil { keep(nil) } // until the read that ends it
            case .packetSent:
                loseCarrier(.receiverWritten)
                // Also what was read between two attempts: only a read after the last packet stands.
                if known != nil { keep(nil) }
            case .bluetoothPacketSent:
                loseCarrier(.receiverWritten)
                gathering = .failure(.init(kind: .noReads))
            default: break
            }
        }
    }

    /// A whole read is what the keyboard holds, so it is the best there is to write from. What it says of
    /// the changes made since the whole read before it comes first.
    private func adopt(_ block: ReceiverBlock, at date: Date) {
        if memory.unclear != nil {
            memory.settle(block.bytes)
            saveOutcome()
        } else if let known, known.writes > 0 {
            let strays = BluetoothKnown.strays(from: known.bytes, to: block.bytes)
            if !strays.isEmpty {
                let review = BluetoothReview(readAt: date.ISO8601Format(), changes: strays)
                memory.review = review
                saveOutcome()
                try? journal.note(.needed, review)
            }
        }
        keep(BluetoothKnown(block, at: date))
    }

    /// The cable is what the owner is told to use when something is not right. What a restore puts there
    /// can be held against nothing that was there before, so a hold ends; a lock does not.
    private func releaseByCable() {
        guard !memory.isLocked, memory.unclear != nil || memory.review != nil else { return }
        if let unclear = memory.unclear { try? journal.noteCable(ended: .unclear, since: unclear.time) }
        if let review = memory.review { try? journal.noteCable(ended: .review, since: review.readAt) }
        (memory.unclear, memory.review) = (nil, nil)
        saveOutcome()
    }

    /// What a read over Bluetooth brings is held against what is known, and never put into it.
    private func compare(_ read: WirelessReading.BluetoothConfig) {
        if let known, !known.isStale, !known.agrees(with: read) { keep(known.outdated()) }
    }

    private func keep(_ new: BluetoothKnown?) {
        known = new
        do {
            // An outcome or a review that is not in its file would be forgotten at the next start, and
            // the block with it has to be, too.
            try knownStore.save(isUnsaved ? nil : new)
            isKnownUnsaved = false
        } catch { isKnownUnsaved = true }
    }

    /// What is in `memory` holds in any case.
    private func saveOutcome() { do { try store.save(memory) } catch { isUnsaved = true } }

    private func loseCarrier(_ kind: BluetoothProblem.Kind) { if case .success = carrier { carrier = .failure(.init(kind: kind)) } }
    private func loseGathering(_ kind: BluetoothProblem.Kind) { if case .success = gathering { gathering = .failure(.init(kind: kind)) } }

    /// A key that was used after the newest read may have changed a setting. The keys were at rest for
    /// `WirelessMonitor.quietTime` before that read, so any later event is a new one.
    private func forget(lastKeyAt: TimeInterval) {
        if case .success(let known) = gathering, let newest = known.newestSentAt, lastKeyAt >= newest { loseGathering(.keysUsed) }
    }

    // MARK: What may be done

    /// What is decided from, taken in one go. Everything that reads the disk comes after that, off `lock`.
    private struct Facts {
        let situation: BluetoothSituation
        let isOn: Bool
        let memory: BluetoothMemory
        let isUnsaved: Bool
        let gathered: BluetoothGathering?
        let made: Result<BluetoothBlock, BluetoothBlock.Obstacles>
    }

    private func facts(_ situation: BluetoothSituation) -> Facts {
        let isOn = setting.allowsBluetoothWrites
        return lock.withLock {
            forget(lastKeyAt: situation.lastKeyAt)
            var gathered = try? gathering.get()
            gathered?.forget(at: situation.now)
            return Facts(
                situation: situation, isOn: isOn, memory: memory, isUnsaved: isUnsaved, gathered: gathered,
                made: BluetoothBlock.make(from: gathering, carrier, at: situation.now))
        }
    }

    /// What the experiment would send, or why it may not run. Asked before the keyboard is opened.
    private func target(of experiment: BluetoothExperiment, _ facts: Facts, hasWayBack: () -> Bool) throws -> BluetoothTarget {
        guard facts.situation.presence == .bluetooth else { throw BluetoothRefusal.notOnBluetooth }
        guard facts.situation.access == .granted else { throw BluetoothRefusal.noAccess }
        guard facts.isOn else { throw BluetoothRefusal.off }
        guard !facts.memory.isLocked else { throw BluetoothRefusal.locked }
        guard !facts.isUnsaved else { throw BluetoothRefusal.notSaved }
        guard facts.memory.isOpen(experiment) else { throw BluetoothRefusal.notYet }
        guard case .success(let block) = facts.made else { throw BluetoothRefusal.notGathered }
        if experiment.plan.changesEffect, block.bytes[BluetoothTarget.effectOffset] == BluetoothExperiment.effectThatHoldsAFlag { throw BluetoothRefusal.gameMode }
        guard hasWayBack() else { throw BluetoothRefusal.noBackup }
        return try experiment.target(from: block, editing)
    }

    /// `shown`: the block the owner said yes to, as it is to be sent.
    func target(for experiment: BluetoothExperiment, shown: String, _ situation: BluetoothSituation) throws -> BluetoothTarget {
        let target = try target(of: experiment, facts(situation), hasWayBack: hasWayBack)
        guard ReceiverBlock.hex(target.bytes) == shown else { throw BluetoothRefusal.notAsShown }
        return target
    }

    func perform(
        _ experiment: BluetoothExperiment, _ target: BluetoothTarget, over channel: BluetoothWriteChannel, rest: WirelessRest,
        lastKeyAt: @escaping () -> TimeInterval, notBefore: TimeInterval, date: @escaping () -> Date, log: @escaping (WirelessLogEntry) -> Void
    ) -> Error? {
        let writer = BluetoothWriter(
            channel: channel, rest: rest, lastKeyAt: lastKeyAt, notBefore: notBefore, journal: journal, date: date, log: log)
        // Its first whole read is held against this run and nothing else, so no lighting may be written before.
        let known = lock.withLock { self.known }
        func willSend() throws {
            do {
                try remember { $0.running = BluetoothOrder(experiment).rawValue }
                try endKnown()
            } catch { throw BluetoothRefusal.noJournal }
        }
        do {
            let run = try ReceiverEditing.uninterrupted { try writer.run(experiment, target, willSend: willSend) }
            // At once, so that there is no moment without either the mark or the outcome in the file.
            lock.withLock {
                memory.note(run)
                memory.running = nil
                saveOutcome()
            }
            return nil
        } catch {
            try? remember { $0.running = nil }
            lock.withLock { restore(known) }
            return error
        }
    }

    // MARK: The lighting

    /// What a change of the lighting is made from, or why it may not be made. Asked before the keyboard is
    /// opened. Nil: the keyboard has these settings already.
    func target(for change: ReceiverEditing.Lighting, _ situation: BluetoothSituation) throws -> BluetoothTarget? {
        guard situation.presence == .bluetooth else { throw BluetoothRefusal.notOnBluetooth }
        guard situation.access == .granted else { throw BluetoothRefusal.noAccess }
        guard setting.allowsBluetoothLighting else { throw BluetoothLightingRefusal.off }
        let (known, state) = lock.withLock { (self.known, lightingState()) }
        if let refusal = Self.refusal(in: state) { throw refusal }
        guard change.effectId != Int(BluetoothExperiment.effectThatHoldsAFlag) else { throw BluetoothLightingRefusal.gameMode }
        guard let known else { throw BluetoothLightingRefusal.nothingKnown }
        guard hasWayBack() else { throw BluetoothRefusal.noBackup }
        let target = try BluetoothTarget(known) { try editing.lighting(change, on: $0) }
        return target.intended.isEmpty ? nil : target
    }

    private static func refusal(in state: BluetoothLightingReply.State) -> Error? {
        switch state {
        case .locked: return BluetoothRefusal.locked
        case .unsaved: return BluetoothRefusal.notSaved
        case .held: return BluetoothLightingRefusal.held
        case .review: return BluetoothLightingRefusal.review
        case .none: return BluetoothLightingRefusal.nothingKnown
        case .stale: return BluetoothLightingRefusal.stale
        case .gameMode: return BluetoothLightingRefusal.gameMode
        case .ready: return nil
        }
    }

    /// Why nothing may be written now, the first reason of them. Under `lock`.
    private func lightingState() -> BluetoothLightingReply.State {
        if memory.isLocked { return .locked }
        if isUnsaved || isKnownUnsaved { return .unsaved }
        if memory.unclear != nil { return .held }
        if memory.review != nil { return .review }
        guard let known else { return .none }
        if known.isStale { return .stale }
        return known.bytes[BluetoothTarget.effectOffset] == BluetoothExperiment.effectThatHoldsAFlag ? .gameMode : .ready
    }

    /// What was sent and how it went is in `lightingReply`; an error means that nothing was.
    func change(
        _ target: BluetoothTarget, over channel: BluetoothWriteChannel, rest: WirelessRest, lastKeyAt: @escaping () -> TimeInterval,
        notBefore: TimeInterval, date: @escaping () -> Date, log: @escaping (WirelessLogEntry) -> Void
    ) -> Error? {
        // `target(for:)` asked all of this, on the same queue and right before. Asked again, so that this
        // does not hang on who calls it and when.
        guard setting.allowsBluetoothLighting else { return BluetoothLightingRefusal.off }
        let (known, last, state) = lock.withLock { (self.known, lastChange, lightingState()) }
        if let refusal = Self.refusal(in: state) { return refusal }
        guard let known, known.bytes == target.block.bytes else { return BluetoothLightingRefusal.nothingKnown }
        if let keyboard = known.keyboard, channel.keyboard != keyboard {
            lock.withLock { keep(nil) }
            return BluetoothLightingRefusal.otherKeyboard
        }
        let isFirst = channel.connectionID == nil || last?.connectionID != channel.connectionID
        // By both clocks: the one of `rest` stands still while the Mac sleeps.
        let age = last.map { Moment(date: date(), uptime: rest.now()).seconds(since: $0.readAt) } ?? .infinity
        let served = isFirst ? nil : last?.read.flatMap {
            age < BluetoothWriter.Timing.freshFor && lastKeyAt() < $0.sentAt && BluetoothReadyTarget.hasAll([$0]) ? $0 : nil
        }
        let writer = BluetoothWriter(
            channel: channel, rest: rest, lastKeyAt: lastKeyAt, notBefore: notBefore, journal: journal, date: date, log: log)
        /// The file says that nothing is known until the outcome is in it.
        func willSend() throws {
            do {
                try remember { $0.running = BluetoothOrder.lighting.rawValue }
                try lock.withLock { try knownStore.save(nil) }
            } catch { throw BluetoothRefusal.noJournal }
        }
        do {
            let (run, read) = try ReceiverEditing.uninterrupted { try writer.change(target, served: served, isFirst: isFirst, willSend: willSend) }
            lock.withLock {
                let written = known.written(on: channel.keyboard)
                keep(run.outcome.isDone ? known.replaced(by: target, at: date(), on: channel.keyboard) : run.outcome == .changed ? written.outdated() : written)
                let (now, sentAt) = (rest.now(), read?.sentAt ?? rest.now())
                lastChange = (channel.connectionID, run.outcome.isDone ? read : nil, Moment(date: date().addingTimeInterval(sentAt - now), uptime: sentAt))
                memory.note(run, from: target)
                memory.running = nil
                saveOutcome()
            }
            return nil
        } catch {
            try? remember { $0.running = nil }
            let isChanged = error as? BluetoothRefusal == .changed
            lock.withLock { restore(isChanged ? known.outdated() : known) }
            switch error as? BluetoothRefusal {
            case .changed: return BluetoothLightingRefusal.stale
            case .keysInUse: return BluetoothLightingRefusal.keysInUse
            case .notAnswering: return BluetoothLightingRefusal.notAnswering
            default: return error
            }
        }
    }

    /// The owner read what a whole read found and lets it go on from there.
    func review(_ log: (WirelessLogEntry) -> Void) throws {
        guard let review = lock.withLock({ memory.review }) else { throw BluetoothLightingRefusal.nothingToReview }
        do {
            try journal.note(.given, review)
            try remember { $0.review = nil }
        } catch {
            lock.withLock { memory.review = review }
            throw BluetoothRefusal.noJournal
        }
        log(.bluetoothReviewed)
    }

    private func endKnown() throws {
        try lock.withLock {
            try knownStore.save(nil)
            known = nil
        }
    }

    /// Nothing went out: it is still known.
    private func restore(_ old: BluetoothKnown?) { if let old { keep(old) } }

    /// Reads nothing from the disk.
    func lightingReply(_ situation: BluetoothSituation) -> BluetoothLightingReply {
        let isOn = setting.allowsBluetoothLighting
        return lock.withLock {
            let state = lightingState()
            return BluetoothLightingReply(
                isOn: isOn, isWritable: isOn && situation.presence == .bluetooth && situation.access == .granted && state == .ready, state: state,
                known: known.map { known in
                    let at = known.at.ISO8601Format()
                    return .init(
                        source: known.source.rawValue, at: at,
                        config: .init(PartialWirelessConfig(known), readAt: at, isOld: known.isStale))
                },
                last: memory.lighting, changes: state == .review ? memory.review?.changes ?? [] : state == .locked ? memory.lockedFor ?? [] : [])
        }
    }

    /// Takes effect even when it cannot be saved, which throws.
    private func remember(_ change: (inout BluetoothMemory) -> Void) throws {
        try lock.withLock {
            change(&memory)
            try store.save(memory)
        }
    }

    /// `isWriting`: a write is under way, or waits for its turn. Then the disk is left alone, and no
    /// step says anything but how it went last.
    func state(_ situation: BluetoothSituation, isBusy: Bool, isWriting: Bool) -> BluetoothStateReply {
        let facts = facts(situation)
        var known: Bool?
        func isBackedUp() -> Bool { // looked up once, if at all
            let answer = known ?? seemsToHaveWayBack()
            known = answer
            return answer
        }
        let steps: [BluetoothStateReply.Step] = BluetoothExperiment.allCases.map { experiment in
            var target: BluetoothTarget?
            var refusal: BridgeFailure?
            if !isWriting { do { target = try self.target(of: experiment, facts, hasWayBack: isBackedUp) } catch { refusal = BridgeFailure(error) } }
            return .init(
                id: experiment, isEnabled: target != nil && !isBusy, refusal: refusal, block: target.map { ReceiverBlock.hex($0.bytes) },
                intended: target?.intended ?? [], last: facts.memory.run(of: experiment))
        }
        let block = try? facts.made.get()
        var problems: [BluetoothProblem] = []
        if case .failure(let obstacles) = facts.made { problems = obstacles.problems }
        return BluetoothStateReply(
            isOnBluetooth: situation.presence == .bluetooth, isOn: facts.isOn, isLocked: facts.memory.isLocked, isUnsaved: facts.isUnsaved,
            reads: facts.gathered?.count ?? 0,
            packets: (0..<PartialWirelessConfig.packetCount).map { index in
                .init(
                    index: index, seen: facts.gathered?.seen(index) ?? 0, origin: block?.origins[index].rawValue,
                    payload: block.map { ReceiverBlock.hex($0.payload(of: index)) })
            },
            problems: problems, block: block.map { ReceiverBlock.hex($0.bytes) }, steps: steps, lighting: lightingReply(situation))
    }
}
