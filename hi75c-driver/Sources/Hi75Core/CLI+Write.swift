import Foundation

extension CLI {
    private var controller: Controller {
        Controller(
            keyboard: context.keyboard, listDevices: context.listDevices,
            supportDirectory: context.supportDirectory, now: context.now, sleep: context.sleep,
            criticalSection: context.criticalSection)
    }

    /// For the commands that write without the controller. `probe --backup-dir` writes nothing to the
    /// keyboard, and a folder the user chose is never cleaned.
    var backupKeeper: BackupKeeper { BackupKeeper(supportDirectory: context.supportDirectory, isCheck: false) }

    func set(effect: Int?, brightness: Int?, speed: Int?, color: Int?) throws {
        show(try controller.setLighting(effectId: effect, brightness: brightness, speed: speed, color: color))
    }

    func keyboardSettings() throws { try showSettings(controller.readState()) }

    func setKeyboard(_ setting: KeyboardSetting) throws {
        switch setting {
        case .sleep(let value): try showSettings(controller.setSleepTimer(value: value))
        case .knob(let value): try showSettings(controller.setKnobMode(value: value))
        }
    }

    private func showSettings(_ state: StateReply) throws {
        guard let settings = state.settings else {
            throw Hi75Error.badTrailer(Array((Hex.parse(state.rawHex) ?? []).suffix(2)))
        }
        say(Strings.sleepTimerSetting(offset: ConfigField.sleepTimer, settings.sleepTimer))
        say(Strings.knobModeSetting(offset: ConfigField.knobMode, settings.knobMode))
        say(Strings.debounceSetting(offset: ConfigField.debounce, settings.debounce))
    }

    func restore(id: String) throws {
        show(try controller.restoreBackup(id: id))
        say(Strings.backupRestored(id))
    }

    func backups() throws {
        let list = try controller.listBackups()
        if list.backups.isEmpty { say(Strings.noBackups) }
        for entry in list.backups {
            let line = Strings.backupLine(id: entry.id, createdAt: entry.createdAt, effect: entry.effectId, entry.reason)
            say(entry.id == list.original.id ? Strings.markedAsOriginal(line) : line)
        }
        switch list.original.state {
        case .none, .saved: break
        case .missing: say(Strings.originalMissing(list.original.id ?? ""))
        case .damaged: say(Strings.originalDamaged)
        }
    }

    func api(method: String, json: String) throws {
        do {
            let reply = try controller.handle(method: method, paramsJSON: Data(json.utf8))
            context.out(String(decoding: reply, as: UTF8.self))
        } catch let error as Hi75Error {
            context.err("code: \(error.code)")
            throw error
        }
    }

    private func show(_ state: StateReply) {
        say(Strings.effectLine(state.effectId))
        if let slot = state.slots?.first(where: { $0.effect == state.effectId }) {
            say(Strings.slotLine(brightness: slot.brightness, speed: slot.speed, colour: slot.color))
        }
    }

    // MARK: Self-test

    /// Changes one unused byte, puts the original block back, and checks that the keyboard ends
    /// up byte-identical to how it started. What it says about the final state is observed by
    /// one last read, not assumed.
    ///
    /// From the first write to that last read nothing is printed, no signal gets through and no
    /// one else can use the keyboard, so nothing can leave the byte changed.
    func selfTestWrite() throws {
        let run = try context.keyboard.withDevice { transport in
            try backupKeeper.cleaningUp { try context.criticalSection { try runSelfTest(transport) } }
        }
        say(Strings.checksumBefore(Hex.sha256(run.initial.bytes)))
        for change in run.verifiedChanges { say(Strings.writtenAndVerified(change.text)) }
        say(run.final.map { Strings.checksumAfter(Hex.sha256($0.bytes)) } ?? Strings.checksumUnknown)

        let isBack = run.final == run.initial
        if run.toggleFailure == nil, isBack {
            say(Strings.originalWrittenBack)
            say(Strings.selfTestPassed(ConfigBlock.size))
            return
        }
        let details = [
            run.toggleFailure ?? Strings.toggledButNotBack,
            Strings.currentState(finalState(run.final, initial: run.initial)),
            isBack ? nil : Strings.howToGoBack(run.initialBackupID),
        ]
        throw Hi75Error.selfTestFailed(.joined(details.compactMap { $0 }, separator: "\n"))
    }

    private struct SelfTestRun {
        let initial: ConfigBlock
        /// The backup that holds `initial`. Later backups hold the toggled block and are labelled so.
        let initialBackupID: String
        let verifiedChanges: [ByteChange]
        let toggleFailure: LocalizedText?
        /// Nil when the keyboard could not be read at the end.
        let final: ConfigBlock?
    }

    /// Throws only when nothing was written.
    private func runSelfTest(_ transport: Transport) throws -> SelfTestRun {
        func freshRead() -> ConfigBlock? { try? Session.open(transport).readConfigUnchecked() }

        let initial = try Session.open(transport).readValidatedConfig()
        let writer = ConfigWriter(
            transport: transport, calibration: nil, backupRoot: Backup.root(in: context.supportDirectory),
            now: context.now, sleep: context.sleep, criticalSection: context.criticalSection)

        let backupID: String
        var changes: [ByteChange] = []
        var toggleFailure: LocalizedText?
        do {
            guard case .written(let toggled, let id) = try writer.apply(.selfTestToggle) else {
                throw Hi75Error.selfTestNotApplicable(Strings.nothingToToggle)
            }
            backupID = id
            changes = initial.block.changes(to: toggled.block)
        } catch Hi75Error.writeVerificationFailed(let failure) {
            backupID = failure.backupID
            toggleFailure = failure.summary
        }

        // A write that seems to have failed may have landed, so look before writing again, and
        // never fall back to the toggled block. Errors are dropped: the last read decides.
        for attempt in 1...Self.restoreAttempts {
            if freshRead() == initial.block { break }
            if (try? writer.apply(.restore(initial), fallback: initial, backupLabel: .selfTestState)) != nil { break }
            if attempt < Self.restoreAttempts { context.sleep(Self.restoreRetryDelay) }
        }
        return SelfTestRun(
            initial: initial.block, initialBackupID: backupID, verifiedChanges: changes,
            toggleFailure: toggleFailure, final: freshRead())
    }

    private static let restoreAttempts = 3
    private static let restoreRetryDelay: TimeInterval = 0.5

    private func finalState(_ final: ConfigBlock?, initial: ConfigBlock) -> LocalizedText {
        guard let final else { return Strings.stateUnknown }
        let changes = initial.changes(to: final)
        if changes.isEmpty { return Strings.stateIsOriginal(ConfigBlock.size) }
        let list = changes.map {
            Strings.byteNow("cfg[\($0.offset)]", before: Hex.byte($0.before), now: Hex.byte($0.after))
        }
        return Strings.stateDiffers(changes.count, .joined(list, separator: "; "))
    }
}
