import Foundation

/// The complete API behind the GUI. Safe to call from any thread: every method runs entirely
/// under the device lock, so transfers from two calls, or two processes, can never interleave.
/// A method fails with `busy` when it cannot get the lock within a few seconds.
public final class Controller: @unchecked Sendable { // all stored closures are called under the device lock
    let keyboard: KeyboardAccess
    private let listDevices: () throws -> [USBDeviceID]
    let now: () -> Date
    let sleep: (TimeInterval) -> Void
    let criticalSection: CriticalSection
    let supportDirectory: URL
    let backupRoot: URL
    let backupKeeper: BackupKeeper
    let calibrationStore: CalibrationStore
    /// Touched only while the device lock is held.
    var shownPalette = ShownPalette()
    // What a poll shows of the files, without reading them again each time. Likewise under the lock.
    let backupLook: BackupLook
    let shownCalibration = Remembered<Calibration?>()
    private let shownOriginalPalette = Remembered<OriginalPaletteState>()

    /// `calibrationFile` and `lockFile` default to `calibration.json` and `device.lock` in the
    /// support folder. Everything that talks to the keyboard must use the same lock file.
    /// `isCheck` is for unattended checks: the backups are then only looked at, see `BackupKeeper`.
    public convenience init(
        openTransport: @escaping () throws -> Transport,
        listDevices: @escaping () throws -> [USBDeviceID],
        supportDirectory: URL,
        calibrationFile: URL? = nil,
        lockFile: URL? = nil,
        now: @escaping () -> Date = { Date() },
        sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        criticalSection: CriticalSection = .unguarded,
        isCheck: Bool = false
    ) {
        self.init(
            keyboard: KeyboardAccess(
                openTransport: openTransport,
                lock: DeviceLock(url: lockFile ?? DeviceLock.url(in: supportDirectory))),
            listDevices: listDevices, supportDirectory: supportDirectory, calibrationFile: calibrationFile,
            now: now, sleep: sleep, criticalSection: criticalSection, isCheck: isCheck)
    }

    init(
        keyboard: KeyboardAccess, listDevices: @escaping () throws -> [USBDeviceID], supportDirectory: URL,
        calibrationFile: URL? = nil, now: @escaping () -> Date, sleep: @escaping (TimeInterval) -> Void,
        criticalSection: CriticalSection, isCheck: Bool = false
    ) {
        self.keyboard = keyboard
        self.listDevices = listDevices
        self.now = now
        self.sleep = sleep
        self.criticalSection = criticalSection
        self.supportDirectory = supportDirectory
        backupRoot = Backup.root(in: supportDirectory)
        backupLook = BackupLook(supportDirectory: supportDirectory)
        backupKeeper = BackupKeeper(supportDirectory: supportDirectory, isCheck: isCheck)
        calibrationStore = CalibrationStore(
            url: calibrationFile ?? supportDirectory.appendingPathComponent("calibration.json"))
    }

    // MARK: Reading

    /// Never fails because of a keyboard that cannot be opened or read: `model` or `osMode` is
    /// then nil, and the next call reports the actual error.
    public func status() throws -> StatusReply {
        try keyboard.exclusively { turn in
            let devices = try listDevices()
            let wired = devices.contains(.wired)
            let (model, session) = wired ? identify(turn) : (nil, nil)
            if session == nil { shownPalette = ShownPalette() } // the next keyboard may hold other colours
            let config = session.flatMap { try? readConfigForDisplay($0) }
            return StatusReply(
                connection: wired ? .wired : .none, dongle: devices.contains(.dongle),
                model: model.map { String(format: "%02X", $0) },
                osMode: config.flatMap { $0.hasValidTrailer ? Int($0[ConfigField.osMode]) : nil },
                calibration: calibrationToShow().map(CalibrationReply.init),
                backups: backupLook.count,
                originalPalette: shownOriginalPalette.value(of: OriginalPalette.url(in: supportDirectory)) {
                    OriginalPalette.state(in: supportDirectory)
                }, version: ToolInfo.version)
        }
    }

    /// Only to be shown. A write asks `calibrationStore` itself.
    func calibrationToShow() -> Calibration? { shownCalibration.value(of: calibrationStore.url, read: calibrationStore.load) }

    public func readState() throws -> StateReply {
        try keyboard.withDevice { transport in
            let session = try Session.open(transport)
            let config = try readConfigForDisplay(session)
            refreshShownPalette { session }
            return state(config)
        }
    }

    public func snapshot() throws -> SnapshotReply {
        try keyboard.withDevice { transport in
            let config = try readConfigForDisplay(Session.open(transport))
            guard config.hasValidTrailer else { throw Hi75Error.badTrailer(config.tail) }
            return SnapshotReply(rawHex: Hex.compact(config.bytes))
        }
    }

    // MARK: Calibration

    func calibrationAnalyze(_ parameters: AnalyzeParameters) throws -> AnalysisReply {
        try keyboard.exclusively { turn in
            try refuseOtherModel(turn)
            let before = try ValidatedConfig(hex: parameters.before, name: "before")
            let after = try ValidatedConfig(hex: parameters.after, name: "after")
            let changes = before.block.changes(to: after.block)
            let change = changes.count == 1 ? changes.first : nil

            func reply(_ base: SlotHypothesis?, faster: Bool? = nil, _ message: LocalizedText) -> AnalysisReply {
                AnalysisReply(
                    ok: base != nil, slotBase: base?.rawValue, offset: change?.offset,
                    from: change.map { Int($0.before) }, to: change.map { Int($0.after) },
                    effectId: Int(before.effectID), speedFasterIsHigher: faster, message: message)
            }
            let analysis: CalibrationAnalyzer.Analysis
            switch parameters.kind {
            case .brightness: analysis = CalibrationAnalyzer.analyze(before: before, after: after)
            case .speed: analysis = CalibrationAnalyzer.analyzeSpeed(before: before, after: after)
            }
            switch analysis {
            case .brightness(let base, let change):
                return reply(base, Strings.foundBrightness(change.text))
            case .speed(let base, let faster, let change):
                return reply(
                    base, faster: faster,
                    faster ? Strings.fasterIsHigher(change.text) : Strings.fasterIsLower(change.text))
            case .inconclusive(let reason, _):
                return reply(nil, Strings.noConclusion(reason))
            }
        }
    }

    /// Concludes the calibration from the measurements themselves; refuses if they do not add up.
    public func calibrationSave(_ evidence: CalibrationEvidence) throws -> CalibrationReply {
        try keyboard.exclusively { turn in
            try refuseOtherModel(turn)
            let calibration = try Calibration(evidence: evidence, measuredAt: Storage.isoStamp(now()))
            try calibrationStore.save(calibration)
            return CalibrationReply(calibration)
        }
    }

    // MARK: Writing

    public func setLighting(
        effectId: Int? = nil, brightness: Int? = nil, speed: Int? = nil, color: Int? = nil
    ) throws -> StateReply {
        try withDeviceForWriting { transport in
            try apply(.lighting(effect: effectId, brightness: brightness, speed: speed, color: color), to: transport)
        }
    }

    /// `value` is in units of 30 s; 0 means never.
    public func setSleepTimer(value: Int) throws -> StateReply {
        try withDeviceForWriting { try apply(.sleepTimer(value), to: $0) }
    }

    /// `value` is 1 for lighting, 0 for volume.
    public func setKnobMode(value: Int) throws -> StateReply {
        try withDeviceForWriting { try apply(.knobMode(value), to: $0) }
    }

    public func listBackups() throws -> BackupListReply {
        try keyboard.exclusively { turn in
            try refuseOtherModel(turn)
            let entries = Backup.list(root: backupRoot)
            return BackupListReply(entries, original: backupKeeper.original(among: entries))
        }
    }

    /// Saves what the keyboard holds now as a backup on this Mac, as `hi75ctl probe` does. Only reads
    /// the keyboard. Nothing is saved unless both blocks were read whole.
    public func backUpNow() throws -> BackupReply {
        try keyboard.withDevice { transport in
            let session = try Session.open(transport)
            let config = try readConfigForDisplay(session)
            guard config.hasValidTrailer else { throw Hi75Error.badTrailer(config.tail) }
            var palette = try session.readPalette()
            if PaletteLayout.problem(in: palette) != nil { // one more read, as for the config
                sleep(Self.rereadDelay)
                palette = try session.readPalette()
            }
            if let problem = PaletteLayout.problem(in: palette) { throw Hi75Error.paletteInvalid(problem) }
            let folder = try Backup.write(
                modelID: session.modelID, config: config, palette: palette, label: BackupLabel(reason: .manual),
                root: backupRoot, date: now())
            _ = backupKeeper.original(among: Backup.list(root: backupRoot)) // this one, if it is the first
            return try BackupReply(Backup.entry(id: folder.lastPathComponent, root: backupRoot))
        }
    }

    public func restoreBackup(id: String) throws -> StateReply {
        try keyboard.exclusively { turn in
            try refuseOtherModel(turn)
            let backup = try Backup.load(id: id, root: backupRoot)
            let transport = try turn.connect()
            return try cleaningUp { try apply(.restore(backup), to: transport) }
        }
    }

    // MARK: Helpers. All of these run while the lock is held.

    static let rereadDelay: TimeInterval = 0.150

    /// Reads the config for the page. While keys are being pressed a read now and then ends in
    /// 00 00 instead of 5A A5, and the next one is good, so a bad trailer gets one more read,
    /// whose result stands. Only for reading: `ConfigWriter` refuses a bad trailer at once.
    func readConfigForDisplay(_ session: Session) throws -> ConfigBlock {
        let first = try session.readConfigUnchecked()
        if first.hasValidTrailer { return first }
        sleep(Self.rereadDelay)
        return try session.readConfigUnchecked()
    }

    /// For every method that writes. Old backups are deleted once `work` is over, with all its writes
    /// verified, undone or given up, while the lock is still held.
    func withDeviceForWriting(_ work: (Transport) throws -> StateReply) throws -> StateReply {
        try keyboard.withDevice { transport in try cleaningUp { try work(transport) } }
    }

    private func cleaningUp(after work: () throws -> StateReply) throws -> StateReply {
        // Deleting changes the folder too, and is no sign of a new palette.
        var isPaletteCurrent = false
        defer { if isPaletteCurrent { shownPalette.backupsChangedAt = Backup.lastChange(in: backupRoot) } }
        return try backupKeeper.cleaningUp {
            defer { isPaletteCurrent = shownPalette.backupsChangedAt == Backup.lastChange(in: backupRoot) }
            return try work()
        }
    }

    func apply(_ edit: ConfigEdit, to transport: Transport) throws -> StateReply {
        let calibration = calibrationStore.load()
        let writer = ConfigWriter(
            transport: transport, calibration: calibration, backupRoot: backupRoot, now: now, sleep: sleep,
            criticalSection: criticalSection)
        forgetShownPaletteIfOutdated() // but no read here: the next `readState` does that
        let config = try writer.apply(edit).config.block
        // This write made a backup too, but did not touch the palette.
        shownPalette.backupsChangedAt = Backup.lastChange(in: backupRoot)
        return state(config)
    }

    /// The model id of the wired keyboard, or nil when it cannot be read, and a session to go on
    /// reading with if it is the supported model.
    private func identify(_ turn: borrowing KeyboardAccess.Turn) -> (model: UInt8?, session: Session?) {
        do {
            let session = try Session.open(turn.connect())
            return (session.modelID, session)
        } catch Hi75Error.wrongModel(let id) { return (id, nil) } catch { return (nil, nil) }
    }

    /// For calls that need no keyboard: they work with none attached, but not with a wrong one.
    private func refuseOtherModel(_ turn: borrowing KeyboardAccess.Turn) throws {
        guard (try? listDevices())?.contains(.wired) == true, let id = identify(turn).model else { return }
        guard id == Session.supportedModel else { throw Hi75Error.wrongModel(id) }
    }
}

// MARK: - Dispatch by name

extension Controller {
    enum Method: String, CaseIterable {
        case status, readState, snapshot, calibrationAnalyze, calibrationSave, setLighting, setSleepTimer, setKnobMode
        case setPaletteColour, resetPaletteColour, restorePalette
        case listBackups, backUpNow, restoreBackup
    }

    /// For those who count the writes. A method that does not exist changes nothing.
    public static func changesKeyboard(_ method: String) -> Bool { Method(rawValue: method)?.changesKeyboard ?? false }

    /// What a change of the lighting over the cable is called; the page and the menu ask for the same one.
    public static let lightingMethod = Method.setLighting.rawValue

    /// Runs the method called `method`. `paramsJSON` is a JSON object; empty data means `{}`.
    public func handle(method: String, paramsJSON: Data) throws -> Data {
        guard let method = Method(rawValue: method) else { throw Hi75Error.unknownMethod(method) }

        func parameters<P: Parameters>(_ type: P.Type) throws -> P { try Self.decode(type, from: paramsJSON) }

        switch method {
        case .status:
            _ = try parameters(NoParameters.self)
            return try Self.encode(status())
        case .readState:
            _ = try parameters(NoParameters.self)
            return try Self.encode(readState())
        case .snapshot:
            _ = try parameters(NoParameters.self)
            return try Self.encode(snapshot())
        case .calibrationAnalyze:
            return try Self.encode(calibrationAnalyze(parameters(AnalyzeParameters.self)))
        case .calibrationSave:
            return try Self.encode(calibrationSave(parameters(CalibrationEvidence.self)))
        case .setLighting:
            let p = try parameters(LightingParameters.self)
            return try Self.encode(setLighting(
                effectId: p.effectId, brightness: p.brightness, speed: p.speed, color: p.color))
        case .setSleepTimer:
            return try Self.encode(setSleepTimer(value: parameters(ValueParameters.self).value))
        case .setKnobMode:
            return try Self.encode(setKnobMode(value: parameters(ValueParameters.self).value))
        case .setPaletteColour:
            let p = try parameters(PaletteColourParameters.self)
            return try Self.encode(setPaletteColour(effectId: p.effectId, slot: p.slot, rgb: p.rgb))
        case .resetPaletteColour:
            let p = try parameters(PaletteSlotParameters.self)
            return try Self.encode(resetPaletteColour(effectId: p.effectId, slot: p.slot))
        case .restorePalette:
            _ = try parameters(NoParameters.self)
            return try Self.encode(restorePalette())
        case .listBackups:
            _ = try parameters(NoParameters.self)
            return try Self.encode(listBackups())
        case .backUpNow:
            _ = try parameters(NoParameters.self)
            return try Self.encode(backUpNow())
        case .restoreBackup:
            return try Self.encode(restoreBackup(id: parameters(RestoreParameters.self).id))
        }
    }

    private static func decode<P: Parameters>(_ type: P.Type, from data: Data) throws -> P {
        let json = data.isEmpty ? Data("{}".utf8) : data
        guard let object = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else {
            throw Hi75Error.invalidParams(Strings.needsObject)
        }
        let unknown = Set(object.keys).subtracting(type.keys).sorted()
        guard unknown.isEmpty else {
            throw Hi75Error.invalidParams(Strings.unknownKeys(unknown.joined(separator: ", ")))
        }
        do { return try JSONDecoder().decode(type, from: json) } catch {
            throw Hi75Error.invalidParams(Strings.missingKeyOrWrongType)
        }
    }

    private static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
}

extension Controller.Method {
    /// Whether it may write to the keyboard. A method that is added has to say so.
    var changesKeyboard: Bool {
        switch self {
        case .setLighting, .setSleepTimer, .setKnobMode, .setPaletteColour, .resetPaletteColour, .restorePalette, .restoreBackup: true
        case .status, .readState, .snapshot, .calibrationAnalyze, .calibrationSave, .listBackups, .backUpNow: false
        }
    }
}
