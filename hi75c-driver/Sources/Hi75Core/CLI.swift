import Foundation

/// Everything the commands need from the outside world, so tests can replace all of it.
public struct CLIContext {
    let keyboard: KeyboardAccess
    let listDevices: () throws -> [USBDeviceID]
    let out: (String) -> Void
    let err: (String) -> Void
    /// True once a print has failed. For `watch`, which would otherwise go on for nobody.
    let isOutputClosed: () -> Bool
    /// Returns nil once the input is closed.
    let readLine: () -> String?
    let now: () -> Date
    let sleep: (TimeInterval) -> Void
    /// Starts catching Ctrl-C; the returned closure tells whether it has been pressed.
    let catchInterrupt: () -> () -> Bool
    let criticalSection: CriticalSection
    let supportDirectory: URL
    let homeDirectory: URL
    let language: Language

    /// `out` and `err` may fail, for example when the reader of a pipe is gone. That is ignored:
    /// what happens to the output must never decide what happens to the keyboard.
    /// `lockFile` defaults to `device.lock` in the support folder.
    public init(
        openTransport: @escaping () throws -> Transport,
        listDevices: @escaping () throws -> [USBDeviceID],
        out: @escaping (String) throws -> Void,
        err: @escaping (String) throws -> Void,
        readLine: @escaping () -> String?,
        now: @escaping () -> Date,
        sleep: @escaping (TimeInterval) -> Void,
        catchInterrupt: @escaping () -> () -> Bool,
        criticalSection: CriticalSection,
        supportDirectory: URL,
        language: Language,
        lockFile: URL? = nil,
        lockTimeout: TimeInterval = 3,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        keyboard = KeyboardAccess(
            openTransport: openTransport,
            lock: DeviceLock(url: lockFile ?? DeviceLock.url(in: supportDirectory), timeout: lockTimeout))
        self.listDevices = listDevices
        var hasFailed = false
        self.out = { do { try out($0) } catch { hasFailed = true } }
        isOutputClosed = { hasFailed }
        self.err = { try? err($0) }
        self.readLine = readLine
        self.now = now
        self.sleep = sleep
        self.catchInterrupt = catchInterrupt
        self.criticalSection = criticalSection
        self.supportDirectory = supportDirectory
        self.homeDirectory = homeDirectory
        self.language = language
    }
}

public struct CLI {
    let context: CLIContext

    public init(context: CLIContext) { self.context = context }

    /// Runs one command and returns the process exit code.
    public func run(_ arguments: [String]) -> Int32 {
        do {
            let command = try Command.parse(arguments)
            // Before the write, so that a command that is cut short leaves none behind.
            if command.mayWrite { WirelessSettingsFile.remove(in: context.supportDirectory) }
            switch command {
            case .help: say(Command.helpText)
            case .status: try status()
            case .probe(let backup, let root): try probe(backup: backup, backupRoot: root)
            case .watch(let interval, let onceAfter): try watch(interval: interval, onceAfter: onceAfter)
            case .learn: try learn()
            case .selfTestWrite: try selfTestWrite()
            case .set(let effect, let brightness, let speed, let color):
                try set(effect: effect, brightness: brightness, speed: speed, color: color)
            case .keyboard: try keyboardSettings()
            case .keyboardSet(let setting): try setKeyboard(setting)
            case .palette: try palette()
            case .paletteSet(let effect, let slot, let rgb): try paletteSet(effect: effect, slot: slot, rgb: rgb)
            case .paletteRestore(let id): try paletteRestore(id: id)
            case .backups: try backups()
            case .restore(let id): try restore(id: id)
            case .api(let method, let json): try api(method: method, json: json)
            }
            return 0
        } catch {
            context.err(LocalizedText(describing: error)[context.language])
            return (error as? Hi75Error)?.exitCode ?? 4
        }
    }

    /// Prints a text in the chosen language. `context.out` is for what is no language: bytes, JSON.
    func say(_ text: LocalizedText) { context.out(text[context.language]) }
}

extension Command {
    /// Whether it may change the keyboard. No default, so that a new command has to say.
    var mayWrite: Bool {
        switch self {
        case .help, .status, .probe, .watch, .learn, .keyboard, .palette, .backups: return false
        case .selfTestWrite, .set, .keyboardSet, .paletteSet, .paletteRestore, .restore: return true
        case .api(let method, _): return Controller.Method(rawValue: method)?.mayWrite ?? false
        }
    }
}

extension Controller.Method {
    /// The same for the methods.
    var mayWrite: Bool {
        switch self {
        case .status, .readState, .snapshot, .calibrationAnalyze, .calibrationSave, .listBackups, .backUpNow: return false
        case .setLighting, .setSleepTimer, .setKnobMode, .setPaletteColour, .resetPaletteColour, .restorePalette, .restoreBackup: return true
        }
    }
}
