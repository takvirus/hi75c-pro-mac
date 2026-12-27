import Foundation
import Hi75Core

/// Why nothing was written over the receiver, or what became of a write that did not work out.
enum ReceiverRefusal: Error, CaseIterable {
    case off, notOnReceiver, noAccess, notOpened, noBackup, keysInUse, notAnswering, incomplete, unsteady, noJournal
    case labClosed, labLocked, labNotYet, labNeedsRestart
    case unchanged, undone, unknown

    var failure: BridgeFailure {
        switch self {
        case .off: return BridgeFailure(code: "receiver_writes_off", message: AppStrings.receiverWritesOff)
        case .notOnReceiver: return BridgeFailure(code: "not_on_receiver", message: AppStrings.notOnReceiver)
        case .noAccess: return BridgeFailure(code: "receiver_no_access", message: AppStrings.receiverNoAccess)
        case .notOpened: return BridgeFailure(code: "receiver_not_opened", message: AppStrings.receiverNotOpened)
        case .noBackup: return BridgeFailure(code: "receiver_no_backup", message: AppStrings.receiverNoBackup)
        case .keysInUse: return BridgeFailure(code: "keys_in_use", message: AppStrings.keysInUse)
        case .notAnswering: return BridgeFailure(code: "receiver_not_answering", message: AppStrings.receiverNotAnswering)
        case .incomplete: return BridgeFailure(code: "receiver_read_incomplete", message: AppStrings.receiverReadIncomplete)
        case .unsteady: return BridgeFailure(code: "receiver_read_unsteady", message: AppStrings.receiverReadUnsteady)
        case .noJournal: return BridgeFailure(code: "receiver_no_journal", message: AppStrings.receiverNoJournal)
        case .labClosed: return BridgeFailure(code: "lab_closed", message: AppStrings.labClosed)
        case .labLocked: return BridgeFailure(code: "lab_locked", message: AppStrings.labLocked)
        case .labNotYet: return BridgeFailure(code: "lab_not_yet", message: AppStrings.labNotYet)
        case .labNeedsRestart: return BridgeFailure(code: "lab_needs_restart", message: AppStrings.labNeedsRestart)
        case .unchanged: return BridgeFailure(code: "receiver_write_unchanged", message: AppStrings.receiverWriteUnchanged)
        case .undone: return BridgeFailure(code: "receiver_write_undone", message: AppStrings.receiverWriteUndone)
        case .unknown: return BridgeFailure(code: "receiver_write_unknown", message: AppStrings.receiverWriteUnknown)
        }
    }
}

/// What the owner allowed: writing over the receiver, and over Bluetooth the experiments and the
/// lighting, of which neither allows the other. Each is off until switched on. Whether the Lab tab is
/// shown is kept here too, because the two experiments are refused while it is not.
public final class ExperimentsSetting: Sendable {
    private let store: PreferencesStore?
    private let lock = NSLock()
    /// Touched only under `lock`.
    nonisolated(unsafe) private var experiments: Experiments

    /// Without a store nothing can be switched on; checks use that.
    public init(store: PreferencesStore?) {
        self.store = store
        experiments = store?.load().experiments ?? Experiments()
    }

    var allowsReceiverWrites: Bool { lock.withLock { experiments.receiverWrites } }
    /// Its switch is in the Lab tab, so while that is hidden it counts as off.
    var allowsBluetoothWrites: Bool { lock.withLock { experiments.bluetoothWrites && experiments.showLab } }
    var allowsBluetoothLighting: Bool { lock.withLock { experiments.bluetoothLighting } }
    var showsLab: Bool { lock.withLock { experiments.showLab } }

    func setReceiverWrites(_ isOn: Bool) throws { try set(\.receiverWrites, isOn) }
    func setBluetoothWrites(_ isOn: Bool) throws { try set(\.bluetoothWrites, isOn) }
    func setBluetoothLighting(_ isOn: Bool) throws { try set(\.bluetoothLighting, isOn) }
    func setShowsLab(_ isOn: Bool) throws { try set(\.showLab, isOn) }

    /// Switching off always takes effect; switching on only once it is saved.
    private func set(_ one: WritableKeyPath<Experiments, Bool>, _ isOn: Bool) throws {
        try lock.withLock {
            var changed = experiments
            changed[keyPath: one] = isOn
            if !isOn { experiments = changed }
            guard store != nil || !isOn else { throw BridgeFailure.readOnly }
            try store?.update { $0.experiments = changed }
            experiments = changed
        }
    }
}

/// What the page can have done over the receiver.
enum ReceiverJob: Equatable {
    case lighting(ReceiverEditing.Lighting)
    /// `isRestarted`: the owner says that the keyboard was switched off and on just before.
    case experiment(LabExperiment, isRestarted: Bool = false)
}

/// What the page gets for the Lab tab and for the Wireless section of the Keyboard tab.
public struct LabStateReply: Codable, Equatable, Sendable {
    public struct Step: Codable, Equatable, Sendable {
        public let id: LabExperiment
        /// May run now.
        public let isEnabled: Bool
        /// The owner has to switch the keyboard off and on first, and say so.
        public let needsRestart: Bool
        @Nullable public var last: LabRun?
    }

    /// The latest read of the config over the receiver.
    public struct Read: Codable, Equatable, Sendable {
        /// The packets that came after each request.
        public let attempts: [[Int]]
        public let isComplete: Bool
        public let readAt: String
    }

    /// The bytes of the latest whole read that differ from those of something else.
    public struct Comparison: Codable, Equatable, Sendable {
        /// The id of a backup, or the name of an experiment.
        public let with: String
        public let changes: [ByteChange]
    }

    /// Whether the page shows the Lab tab.
    public let isShown: Bool
    public let isOnReceiver: Bool
    public let isOn: Bool
    public let isLocked: Bool
    /// Something is being written, or waits for its turn.
    public let isBusy: Bool
    /// Round 2, which this build does not open; see `LabRound2`.
    public let steps: [Step]
    /// Round 1, which is over.
    public let concluded: [LabResult]
    public let census: CensusStateReply
    public let bluetooth: BluetoothStateReply
    @Nullable public var read: Read?
    @Nullable public var backup: Comparison?
    @Nullable public var intended: Comparison?

    /// When there is no reader, as in a check.
    static let off = LabStateReply(
        isShown: false, isOnReceiver: false, isOn: false, isLocked: false, isBusy: false,
        steps: LabExperiment.allCases.map { Step(id: $0, isEnabled: false, needsRestart: $0.plan.needsRestart, last: nil) }, concluded: [],
        census: .off, bluetooth: .off, read: nil, backup: nil, intended: nil)
}

/// Decides what may be written over the receiver, and keeps the memory of the lab. The writing itself
/// is `ReceiverWriter`'s, and `WirelessMonitor` opens the receiver for it.
public final class ReceiverDesk: @unchecked Sendable {
    let setting: ExperimentsSetting
    let journal: ReceiverJournal
    var editing: ReceiverEditing
    /// Replaced only by tests, which run the experiments against a fake keyboard.
    var permit = LabPermit(isOpen: LabRound2.isOpen)
    let census: CensusStore
    /// Everything about writing over Bluetooth is there.
    let bluetooth: BluetoothDesk
    private let store: LabStore
    private let lock = NSLock()
    /// Touched only under `lock`.
    private var memory: LabMemory

    /// `directory` is the support folder, where the backups are.
    public init(directory: URL, setting: ExperimentsSetting) {
        self.setting = setting
        journal = ReceiverJournal(directory: directory)
        editing = ReceiverEditing(supportDirectory: directory)
        store = LabStore(directory: directory)
        census = CensusStore(directory: directory)
        bluetooth = BluetoothDesk(directory: directory, setting: setting, editing: editing, journal: journal)
        memory = store.load()
    }

    /// Asked before the receiver is opened.
    func refusal(of job: ReceiverJob, on presence: WirelessPresence) -> ReceiverRefusal? {
        if case .experiment = job, permit == nil { return .labClosed }
        guard setting.allowsReceiverWrites else { return .off }
        guard presence == .receiver else { return .notOnReceiver }
        if case .experiment(let experiment, let isRestarted) = job {
            let memory = lock.withLock { self.memory }
            if memory.isLocked { return .labLocked }
            if !memory.isOpen(experiment) { return .labNotYet }
            if experiment.plan.needsRestart, !isRestarted { return .labNeedsRestart }
        }
        return editing.canBeUndoneOverTheCable() ? nil : .noBackup
    }

    /// Every line of the log comes by here: for the block the census is compared with, and for what Y3
    /// wants to know.
    func observe(_ entry: WirelessLogEntry, at date: Date) {
        if case .block(let block) = entry { census.keep(block, readAt: date) }
        bluetooth.observe(entry, at: date)
        guard let sighting = LabSighting(entry, at: date) else { return }
        lock.withLock { if memory.note(sighting) { try? store.save(memory) } }
    }

    /// Runs the job. `block`: what the keyboard holds now, when a whole read shows it.
    func perform(_ job: ReceiverJob, with writer: ReceiverWriter) -> (error: Error?, block: ReceiverBlock?) {
        do {
            switch job {
            case .lighting(let change):
                let outcome = try ReceiverEditing.uninterrupted { try writer.writeLighting(change) }
                switch outcome.state {
                case .written: return (nil, outcome.block)
                case .unchanged: return (ReceiverRefusal.unchanged, outcome.block)
                case .undone: return (ReceiverRefusal.undone, outcome.block)
                case .notVerified, .unknown, .asExpected, .ignored, .unconfirmed, .unexpected, .kept, .fromStored, .fromLastSent, .notApplied:
                    return (ReceiverRefusal.unknown, outcome.block)
                }
            case .experiment(let experiment, let isRestarted): return (nil, try run(experiment, isRestarted: isRestarted, with: writer))
            }
        } catch { return (error, nil) }
    }

    private func run(_ experiment: LabExperiment, isRestarted: Bool, with writer: ReceiverWriter) throws -> ReceiverBlock? {
        guard let permit else { throw ReceiverRefusal.labClosed }
        defer { try? remember { $0.running = nil } }
        let willSend = { [self] (target: ReceiverTarget) in
            do {
                try remember {
                    $0.running = experiment.rawValue
                    $0.lastIntended = .init(experiment: experiment.rawValue, block: ReceiverBlock.hex(target.bytes))
                }
            } catch { throw ReceiverRefusal.noJournal }
        }
        let seen = lock.withLock { memory.sightings } ?? []
        let restart = experiment.plan.needsRestart ? LabRun.Restart(isAttested: isRestarted, seen: seen) : nil
        let (run, block) = try ReceiverEditing.uninterrupted {
            try writer.run(
                experiment, by: permit, restart: restart, willSend: willSend, willLock: { [self] in try? remember { $0.isLocked = true } })
        }
        try? remember { $0.note(run) }
        return block
    }

    /// Takes effect even when it cannot be saved, which throws.
    private func remember(_ change: (inout LabMemory) -> Void) throws {
        try lock.withLock {
            change(&memory)
            try store.save(memory)
        }
    }

    func state(
        presence: WirelessPresence?, isBusy: Bool, census: CensusStateReply, bluetooth: BluetoothStateReply, read: LabStateReply.Read?, block: ReceiverBlock?
    ) -> LabStateReply {
        let memory = lock.withLock { self.memory }
        let isOnReceiver = presence == .receiver
        let isOn = setting.allowsReceiverWrites
        return LabStateReply(
            isShown: setting.showsLab, isOnReceiver: isOnReceiver, isOn: isOn, isLocked: memory.isLocked, isBusy: isBusy,
            steps: LabExperiment.allCases.map {
                .init(
                    id: $0,
                    isEnabled: permit != nil && isOn && isOnReceiver && !isBusy && !memory.isLocked && block != nil && memory.isOpen($0),
                    needsRestart: $0.plan.needsRestart, last: memory.run(of: $0))
            },
            concluded: memory.results, census: census, bluetooth: bluetooth,
            read: read,
            backup: block.flatMap { editing.differencesFromNewestBackup($0.bytes) }.map { .init(with: $0.id, changes: $0.changes) },
            intended: block.flatMap { block in
                guard let last = memory.lastIntended, let bytes = ReceiverBlock.bytes(ofHex: last.block), bytes.count == block.bytes.count else { return nil }
                return .init(with: last.experiment, changes: ReceiverBlock.changes(from: bytes, to: block.bytes))
            })
    }
}
