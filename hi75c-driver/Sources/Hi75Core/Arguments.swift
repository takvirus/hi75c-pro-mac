import Foundation

/// What `keyboard-set` changes: one byte per call, so that each can be tried by itself.
enum KeyboardSetting: Equatable {
    case sleep(Int)
    case knob(Int)
}

/// A parsed command line.
enum Command: Equatable {
    case help
    case status
    case probe(backup: Bool, backupRoot: String?)
    case watch(interval: TimeInterval, onceAfter: TimeInterval?)
    case learn
    case selfTestWrite
    case set(effect: Int?, brightness: Int?, speed: Int?, color: Int?)
    case keyboard
    case keyboardSet(KeyboardSetting)
    case palette
    case paletteSet(effect: Int, slot: Int, rgb: [UInt8])
    case paletteRestore(id: String)
    case backups
    case restore(id: String)
    case api(method: String, json: String)

    static func parse(_ arguments: [String]) throws -> Command {
        guard let name = arguments.first, name != "help",
            !arguments.contains("--help"), !arguments.contains("-h")
        else { return .help }
        var rest = Array(arguments.dropFirst())

        func value(after option: String) throws -> String {
            guard !rest.isEmpty else { throw Hi75Error.usage(Strings.missingValue(option)) }
            return rest.removeFirst()
        }
        func positive(_ option: String, atMost limit: Double) throws -> Double {
            let text = try value(after: option)
            guard let number = Double(text), number > 0, number <= limit else {
                throw Hi75Error.usage(Strings.badValue(text, of: option))
            }
            return number
        }
        /// Reads `--name <integer>` pairs until the arguments run out. Ranges are checked later,
        /// by the same code that serves the GUI.
        func integers(_ allowed: [String]) throws -> [String: Int] {
            var values: [String: Int] = [:]
            while !rest.isEmpty {
                let option = rest.removeFirst()
                guard allowed.contains(option) else { throw Hi75Error.usage(Strings.notAccepted(option, by: name)) }
                let text = try value(after: option)
                guard let number = Int(text) else {
                    throw Hi75Error.usage(Strings.badValue(text, of: option))
                }
                guard values.updateValue(number, forKey: option) == nil else {
                    throw Hi75Error.usage(Strings.repeated(option))
                }
            }
            return values
        }

        switch name {
        case "status", "learn", "selftest-write", "backups", "keyboard", "palette":
            if let extra = rest.first { throw Hi75Error.usage(Strings.notAccepted(extra, by: name)) }
            switch name {
            case "status": return .status
            case "learn": return .learn
            case "backups": return .backups
            case "keyboard": return .keyboard
            case "palette": return .palette
            default: return .selfTestWrite
            }
        case "set":
            let values = try integers(["--effect", "--brightness", "--speed", "--color"])
            guard !values.isEmpty else { throw Hi75Error.usage(Strings.setNeedsOption) }
            return .set(
                effect: values["--effect"], brightness: values["--brightness"],
                speed: values["--speed"], color: values["--color"])
        case "keyboard-set":
            let values = try integers(["--sleep", "--knob"])
            guard values.count == 1 else { throw Hi75Error.usage(Strings.keyboardSetNeedsOne) }
            return .keyboardSet(values["--sleep"].map { .sleep($0) } ?? .knob(values["--knob"]!))
        case "palette-set":
            var rgb: [UInt8]?
            if let at = rest.firstIndex(of: "--rgb") {
                guard at + 1 < rest.count else { throw Hi75Error.usage(Strings.missingValue("--rgb")) }
                let text = rest[at + 1]
                rgb = Hex.parse(text)
                guard rgb?.count == 3 else { throw Hi75Error.usage(Strings.badRGB(text)) }
                rest.removeSubrange(at...at + 1)
            }
            let values = try integers(["--effect", "--slot"])
            guard let rgb, let effect = values["--effect"], let slot = values["--slot"] else {
                throw Hi75Error.usage(Strings.paletteSetNeedsAll)
            }
            return .paletteSet(effect: effect, slot: slot, rgb: rgb)
        case "palette-restore":
            guard rest.count == 1 else { throw Hi75Error.usage(Strings.needsBackupName(name)) }
            return .paletteRestore(id: rest[0])
        case "restore":
            guard rest.count == 1 else { throw Hi75Error.usage(Strings.needsBackupName(name)) }
            return .restore(id: rest[0])
        case "api":
            guard (1...2).contains(rest.count) else { throw Hi75Error.usage(Strings.apiNeedsMethod) }
            return .api(method: rest[0], json: rest.count == 2 ? rest[1] : "")
        case "probe":
            var backup = true
            var root: String?
            while !rest.isEmpty {
                switch rest.removeFirst() {
                case "--no-backup": backup = false
                case "--backup-dir": root = try value(after: "--backup-dir")
                case let other: throw Hi75Error.usage(Strings.notAccepted(other, by: name))
                }
            }
            return .probe(backup: backup, backupRoot: root)
        case "watch":
            var interval = 0.4
            var onceAfter: TimeInterval?
            while !rest.isEmpty {
                switch rest.removeFirst() {
                case "--interval-ms": interval = try positive("--interval-ms", atMost: 3_600_000) / 1000
                case "--once-after": onceAfter = try positive("--once-after", atMost: 86_400)
                case let other: throw Hi75Error.usage(Strings.notAccepted(other, by: name))
                }
            }
            return .watch(interval: interval, onceAfter: onceAfter)
        default:
            throw Hi75Error.usage(Strings.unknownCommand(name))
        }
    }

    static let helpText = Strings.help(
        version: ToolInfo.version, effects: NumberRuns.text(ConfigEdit.selectableEffects), off: FirmwareEffects.off,
        adjustable: NumberRuns.text(FirmwareEffects.adjustable), original: OriginalPalette.id,
        automaticLimit: BackupRule.automaticLimit)
}
