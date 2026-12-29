import Foundation
import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// These go red when anyone widens what the tool can send. Do not relax them to make a
/// change pass: a bad write has reportedly forced a keyboard of this family to be reflashed.
final class SafetyTests: XCTestCase {
    private let allowed: [UInt8] = [0x82, 0x84, 0x8A]
    private let allowedWrites: [UInt8] = [0x04, 0x0A]

    func testOnlyTheThreeReadCommandsExist() {
        XCTAssertEqual(ReadCommand.allCases.map(\.rawValue), allowed)
    }

    func testEveryOtherCommandByteIsRejected() {
        for byte in UInt8.min...UInt8.max {
            XCTAssertEqual(ReadCommand(rawValue: byte) != nil, allowed.contains(byte), Hex.byte(byte))
        }
    }

    func testGoldenFrames() {
        let golden: [(ReadCommand, [UInt8])] = [
            (.model, [0x06, 0x82, 0x01, 0x00, 0x01, 0x00, 0x06, 0x00]),
            (.config, [0x06, 0x84, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00]),
            (.palette, [0x06, 0x8A, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02]),
        ]
        XCTAssertEqual(golden.count, ReadCommand.allCases.count)
        for (cmd, header) in golden {
            let frame = FrameBuilder.readFrame(cmd)
            XCTAssertEqual(frame.count, 520)
            XCTAssertEqual(Array(frame.prefix(8)), header)
            XCTAssertTrue(frame.dropFirst(8).allSatisfy { $0 == 0 })
        }
    }

    func testGoldenConfigWriteFrame() {
        let frame = FrameBuilder.configWriteFrame(Fixture.real)
        XCTAssertEqual(frame.count, 520)
        XCTAssertEqual(Array(frame[0..<8]), [0x06, 0x04, 0x00, 0x00, 0x01, 0x00, 0x80, 0x00])
        XCTAssertEqual(Array(frame[8..<136]), Fixture.real.bytes)
        XCTAssertEqual(Array(frame[134..<136]), [0x5A, 0xA5])
        XCTAssertTrue(frame[136...].allSatisfy { $0 == 0 })
    }

    func testGoldenPaletteWriteFrame() throws {
        let frame = FrameBuilder.paletteWriteFrame(try Fixture.validatedPalette())
        XCTAssertEqual(Array(frame[0..<8]), [0x06, 0x0A, 0x00, 0x00, 0x01, 0x00, 0x00, 0x02])
        XCTAssertEqual(Array(frame[8...]), Fixture.realPalette)
        XCTAssertEqual(frame.count, 520)
    }

    /// The command bytes that can reach the wire, over all 256 values. That these three builders
    /// are all there are is checked by `testFrameBuilderIsPinned`.
    func testWireCommandSet() throws {
        let frames = ReadCommand.allCases.map(FrameBuilder.readFrame) + [
            FrameBuilder.configWriteFrame(Fixture.real), FrameBuilder.paletteWriteFrame(try Fixture.validatedPalette()),
        ]
        let produced = Set(frames.map { $0[1] })
        for byte in UInt8.min...UInt8.max {
            XCTAssertEqual(produced.contains(byte), allowed.contains(byte) || allowedWrites.contains(byte), Hex.byte(byte))
        }
        XCTAssertTrue(frames.allSatisfy { $0[0] == 0x06 && $0.count == 520 })
    }

    /// The only bytes a lighting edit may change: the effect, the flag the firmware keeps with it,
    /// and the effect's own slot. Off has no slot.
    func testLightingOffsetsArePinned() throws {
        for base in [58, 64] {
            let calibration = Fixture.calibration(base)
            for effect in FirmwareEffects.fnCycle {
                let slot = base + 2 * (effect - 1)
                let expected: Set = effect == 0 ? [9, 10] : [9, 10, slot, slot + 1]
                for (edit, current) in [
                    (ConfigEdit.lighting(effect: effect), Fixture.real),
                    (ConfigEdit.lighting(), Fixture.real([10: UInt8(effect)])),
                ] {
                    XCTAssertEqual(
                        try edit.allowedOffsets(current: current, calibration: calibration), expected, "\(edit) base \(base)")
                }
            }
        }
        // Numbers that are no effect may change nothing at all.
        for effect in [9, 14, 19] {
            for (edit, current) in [
                (ConfigEdit.lighting(effect: effect), Fixture.real),
                (ConfigEdit.lighting(), Fixture.real([10: UInt8(effect)])),
            ] {
                XCTAssertThrowsError(try edit.allowedOffsets(current: current, calibration: Fixture.calibration()), "\(edit)")
            }
        }
        // The other edits did not gain the flag.
        XCTAssertEqual(try ConfigEdit.selfTestToggle.allowedOffsets(current: Fixture.real, calibration: nil), [94])
    }

    /// The kinds of edit there are. A new one goes red here first and needs a pin of its own offsets.
    /// Debounce, cfg[3], is on purpose not among them: only a restore may touch it.
    func testTheKindsOfEditArePinned() throws {
        func cases(of name: String, in file: String) throws -> [String] {
            let text = code(try XCTUnwrap(sources()[file]))
            let start = try XCTUnwrap(text.range(of: "enum \(name): Equatable {"))
            let body = text[start.upperBound...].components(separatedBy: "\n}")[0]
            return try matches(#"^ {4}case (\w+)"#, in: body)
        }
        XCTAssertEqual(
            try cases(of: "ConfigEdit", in: "Hi75Core/ConfigEdit.swift"),
            ["lighting", "sleepTimer", "knobMode", "selfTestToggle", "restore"])
        XCTAssertEqual(try cases(of: "PaletteEdit", in: "Hi75Core/Palette.swift"), ["setColour", "restore"])
        XCTAssertEqual(try lines(containing: "ConfigField.debounce").map { $0.components(separatedBy: ":")[0] }, [
            "Hi75Core/CLI+Write.swift", "Hi75Core/ControllerTypes.swift", // both show it
            "Hi75Core/Hypotheses.swift", "Hi75Core/Hypotheses.swift",
        ])
    }

    func testSettingOffsetsArePinned() throws {
        for value in -1...256 {
            for calibration in [nil, Fixture.calibration()] {
                XCTAssertEqual(try ConfigEdit.sleepTimer(value).allowedOffsets(current: Fixture.real, calibration: calibration), [24])
                XCTAssertEqual(try ConfigEdit.knobMode(value).allowedOffsets(current: Fixture.real, calibration: calibration), [26])
            }
        }
    }

    /// Three bytes for a colour, all 23 rows for a restore; the 29 bytes after them never.
    func testPaletteOffsetsArePinned() throws {
        var seen: Set<Int> = []
        for effect in [1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 15, 16, 17, 18] {
            for slot in 0...6 {
                let start = 21 * effect + 3 * slot
                XCTAssertEqual(
                    try PaletteEdit.setColour(effect: effect, slot: slot, rgb: [1, 2, 3]).allowedOffsets(), [start, start + 1, start + 2])
                seen.formUnion(start...start + 2)
            }
        }
        XCTAssertEqual(seen.count, 16 * 21)
        for (effect, slot) in [(0, 0), (9, 0), (14, 0), (19, 0), (22, 0), (23, 0), (-1, 0), (1, 7), (1, -1)] {
            XCTAssertThrowsError(try PaletteEdit.setColour(effect: effect, slot: slot, rgb: [1, 2, 3]).allowedOffsets())
        }
        XCTAssertEqual(try PaletteEdit.restore(SavedPalette(Fixture.realPalette)).allowedOffsets(), Set(0..<483))
    }

    /// A restore may change every byte before the trailer except the OS mode: that one is what the
    /// user set on the keyboard, and most backups hold another one.
    func testRestoreOffsetsArePinned() throws {
        let expected = Set(0..<27).union(28..<126)
        XCTAssertEqual(expected.count, 125)
        for current in [Fixture.real, Fixture.real([9: 1, 10: 18, 27: 2])] {
            for backup in [Fixture.real, Fixture.real([10: 18, 27: 0])] {
                XCTAssertEqual(try ConfigEdit.restore(backup).allowedOffsets(current: current, calibration: nil), expected)
            }
        }
    }

    // MARK: - Source scan

    /// Source text without `//` comments.
    private func code(_ text: String) -> String {
        text.replacingOccurrences(of: #"//.*"#, with: "", options: .regularExpression)
    }

    /// Pins the one file that turns intentions into bytes: its functions, and every number in it
    /// in whatever notation. A new command needs a new number, so it cannot slip in.
    func testFrameBuilderIsPinned() throws {
        let sources = try sources()
        let builder = code(try XCTUnwrap(sources["Hi75Core/FrameBuilder.swift"]))
        XCTAssertEqual(
            try matches(#"\bfunc\s+(\w+)"#, in: builder), ["parameters", "payloadLength", "readFrame", "configWriteFrame", "paletteWriteFrame"])

        let numbers = try matches(#"\b(\d\w*)\b"#, in: builder)
        XCTAssertEqual(numbers, [
            "0x06", "520", "8", // report id, frame length, header length
            "0x01", "0x06", "0x00", // model: sub, length
            "0x00", "0x80", "0x00", // config: sub, length
            "0x00", "0x00", "0x02", // palette: sub, length
            "8", // shift
            "0x00", "0x01", "0x00", "0", // read header, padding
            "0x04", "0x00", "0x00", "0x01", "0x00", "0x80", "0x00", "0", // write header, padding
            "0x0A", "0x00", "0x00", "0x01", "0x00", "0x00", "0x02", // palette write header
        ])
        // The forbidden write commands. 0x06 is legitimate exactly twice: report id and model length.
        for forbidden in ["0x03", "0x08", "0x3", "0x8"] {
            XCTAssertFalse(numbers.contains(forbidden), forbidden)
        }
        let sixes = builder.components(separatedBy: "\n").filter { $0.contains("0x06") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(sixes, [
            "public static let reportID: UInt8 = 0x06",
            "case .model: return (sub: 0x01, lengthLow: 0x06, lengthHigh: 0x00)",
        ])

        // The write commands appear in no other file, but for the config write over the receiver, and
        // for the event frames that are only received, which happen to have the other number.
        for (command, other) in [
            (#"^(.*\b0x0?4\b.*)$"#, ("Hi75AppSupport/ReceiverConfig.swift", "case config = 0x04")),
            (#"(?i)^(.*\b0x0?a\b.*)$"#, ("Hi75AppSupport/WirelessRead.swift", "static let command: UInt8 = 0x0A")),
        ] {
            let users = try sources.mapValues { try matches(command, in: code($0)).map { $0.trimmingCharacters(in: .whitespaces) } }.filter { !$0.value.isEmpty }
            XCTAssertEqual(users.keys.sorted(), [other.0, "Hi75Core/FrameBuilder.swift"], command)
            XCTAssertEqual(users[other.0], [other.1])
        }
        XCTAssertEqual(try lines(containing: "WirelessEvent.command") + lines(containing: "Self.command"), [
            "Hi75AppSupport/WirelessRead.swift: guard let packet = WirelessPacket(frame), packet.command == Self.command, packet.count == 1, packet.index == 0,",
        ], "compared with what comes in, and nothing else")
        // Frames are assembled nowhere else, and only the USB transport asks for them.
        let builders = sources.filter { code($0.value).contains("reportID,") }.keys.sorted()
        XCTAssertEqual(builders, ["Hi75Core/FrameBuilder.swift"])
        let callers = try sources.filter { try !matches(#"FrameBuilder\.(readFrame|configWriteFrame|paletteWriteFrame)\b"#, in: code($0.value)).isEmpty }
        XCTAssertEqual(callers.keys.sorted(), ["Hi75USB/LibUSBTransport.swift"])
    }

    /// One typed read, two typed writes, and a single place that asks for each write.
    func testWritePathIsPinned() throws {
        let sources = try sources().mapValues(code)
        let transport = try XCTUnwrap(sources["Hi75Core/Transport.swift"])
        XCTAssertEqual(try matches(#"func .*"#, in: transport), [
            "func read(_ cmd: ReadCommand) throws -> [UInt8]",
            "func writeConfig(_ block: ValidatedConfig) throws",
            "func writePalette(_ palette: ValidatedPalette) throws",
        ])
        let lines = sources.keys.sorted().flatMap { path in
            sources[path]!.components(separatedBy: "\n").filter { $0.contains("writeConfig") }
                .map { path + ": " + $0.trimmingCharacters(in: .whitespaces) }
        }
        XCTAssertEqual(lines, [
            "Hi75Core/ConfigWriter.swift: let sent = Result { try transport.writeConfig(block) }", // the one caller
            "Hi75Core/Transport.swift: func writeConfig(_ block: ValidatedConfig) throws",
            "Hi75USB/LibUSBTransport.swift: case writeConfig(ValidatedConfig)",
            "Hi75USB/LibUSBTransport.swift: case .writeConfig(let block): return FrameBuilder.configWriteFrame(block)",
            "Hi75USB/LibUSBTransport.swift: case .writeConfig: return Strings.writingConfig",
            "Hi75USB/LibUSBTransport.swift: public func writeConfig(_ block: ValidatedConfig) throws { try send(.writeConfig(block)) }",
        ])
        // Nor does the USB code patch a frame after it was built: every number in it is known.
        XCTAssertEqual(try matches(#"(?<![\w.$])(\d[\w.]*)"#, in: XCTUnwrap(sources["Hi75USB/LibUSBTransport.swift"])), [
            "0x0306", "1", "1500", "0.030", // report, interface, timeout, settle time
            "0", // open succeeded
            "0x21", "0x09", "0", // SET_REPORT
            "0", "0xA1", "0x01", "0", // GET_REPORT
        ])
        // `ValidatedConfig` must have no way in besides its checks.
        func declarations(conformingTo protocols: String, in text: String) throws -> [String] {
            try matches(#"\b(?:struct|extension)\s+ValidatedConfig\s*:[^{\n]*\b("# + protocols + #")\b"#, in: text)
        }
        // Positive controls: the scan sees the real declaration, and would see a bad one.
        XCTAssertEqual(
            try declarations(conformingTo: "Sendable", in: XCTUnwrap(sources["Hi75Core/ValidatedConfig.swift"])), ["Sendable"])
        for bad in ["struct ValidatedConfig: Equatable, Codable {", "extension ValidatedConfig: Decodable {}"] {
            XCTAssertEqual(try declarations(conformingTo: "Codable|Decodable", in: bad).count, 1, bad)
        }
        for (path, text) in sources {
            XCTAssertEqual(try declarations(conformingTo: "Codable|Decodable", in: text), [], path)
        }
    }

    func testPaletteWritePathIsPinned() throws {
        XCTAssertEqual(try lines(containing: "writePalette"), [
            "Hi75Core/PaletteWriter.swift: do { try transport.writePalette(palette) } catch { failure = error }", // the one caller
            "Hi75Core/Transport.swift: func writePalette(_ palette: ValidatedPalette) throws",
            "Hi75USB/LibUSBTransport.swift: case writePalette(ValidatedPalette)",
            "Hi75USB/LibUSBTransport.swift: case .writePalette(let palette): return FrameBuilder.paletteWriteFrame(palette)",
            "Hi75USB/LibUSBTransport.swift: case .writePalette: return Strings.writingPalette",
            "Hi75USB/LibUSBTransport.swift: public func writePalette(_ palette: ValidatedPalette) throws { try send(.writePalette(palette)) }",
        ])
        // A writable palette begins as a read: the ways to make one, and who can.
        XCTAssertEqual(try lines(containing: "ValidatedPalette("), [
            "Hi75Core/Palette.swift: return try ValidatedPalette(checked: bytes)",
            "Hi75Core/Palette.swift: return try ValidatedPalette(checked: saved.bytes[PaletteLayout.colourOffsets] + tail)",
            "Hi75Core/Palette.swift: func readValidatedPalette() throws -> ValidatedPalette { try ValidatedPalette(checked: readPalette()) }",
            "Hi75Core/PaletteWriter.swift: let original = try session.readValidatedPalette()",
        ])
        let palette = code(try XCTUnwrap(sources()["Hi75Core/Palette.swift"]))
        XCTAssertEqual(try matches(#"^(.*\binit\b.*)$"#, in: palette).map { $0.trimmingCharacters(in: .whitespaces) }, [
            "fileprivate init(checked bytes: [UInt8]) throws {", "init(_ bytes: [UInt8]) throws {", // the second is SavedPalette
        ])
        XCTAssertEqual(try sources().values.flatMap {
            try matches(#"\b((?:struct|extension)\s+ValidatedPalette\b.*)"#, in: code($0))
        }, ["struct ValidatedPalette: Equatable, Sendable {"])
    }

    /// The page's ways to the palette, one by one: which method makes which edit. A further method,
    /// a further edit or another writer adds a line here and goes red. What the methods do at run time
    /// is checked over every method there is by `testExactlyThreeMethodsWriteThePalette`.
    func testWhatThePageCanDoToThePaletteIsPinned() throws {
        XCTAssertEqual(try lines(containing: "PaletteWriter("), [
            "Hi75Core/CLI+Palette.swift: try PaletteWriter(",
            "Hi75Core/Controller+Palette.swift: let outcome = try PaletteWriter(",
        ])
        XCTAssertEqual(try lines(containing: ").apply(edit)").filter { $0.contains("Controller") }, ["Hi75Core/Controller+Palette.swift: ).apply(edit)"])
        let text = code(try XCTUnwrap(sources()["Hi75Core/Controller+Palette.swift"]))
        XCTAssertEqual(try matches(#"\b(func \w+|change\(\.\w+\(.*$)"#, in: text), [
            "func setPaletteColour",
            "change(.setColour(effect: Self.effectWithOwnColours(effectId), slot: slot, rgb: colour), on: transport)",
            "func resetPaletteColour",
            "change(.setColour(effect: Self.effectWithOwnColours(effectId), slot: slot, rgb: factory), on: transport)",
            "func restorePalette",
            "change(.restore(OriginalPalette.load(from: supportDirectory)), on: transport)",
            "func effectWithOwnColours", "func change", "func refreshShownPalette", "func forgetShownPaletteIfOutdated", "func state",
        ])
        XCTAssertEqual(try matches(#"\b(change\()"#, in: text).count, 4, "the three calls and the function itself")
        // No edit is made anywhere else on the page's side.
        for edit in [".setColour(", "PaletteEdit"] {
            let users = Set(try lines(containing: edit).map { $0.components(separatedBy: ":")[0] })
            XCTAssertEqual(users.subtracting(["Hi75Core/PaletteWriter.swift"]), [
                "Hi75Core/CLI+Palette.swift", "Hi75Core/Controller+Palette.swift", "Hi75Core/Palette.swift",
            ], edit)
        }
        let users = try sources().filter { try !matches("(?i)(palette)", in: code($0.value)).isEmpty }.keys.sorted()
        XCTAssertEqual(users, [
            "Hi75Core/Arguments.swift", "Hi75Core/CLI+Inspect.swift", "Hi75Core/CLI+Palette.swift", "Hi75Core/CLI.swift",
            "Hi75Core/ConfigWriter.swift", // `palette: nil` in its backups
            "Hi75Core/Controller+Palette.swift", "Hi75Core/Controller.swift", "Hi75Core/ControllerTypes.swift",
            "Hi75Core/FrameBuilder.swift", "Hi75Core/Hi75Error.swift", "Hi75Core/Palette.swift", "Hi75Core/PaletteWriter.swift",
            "Hi75Core/ReadCommand.swift", "Hi75Core/Session.swift", "Hi75Core/Storage.swift",
            "Hi75Core/Strings.swift", // texts only
            "Hi75Core/Transport.swift",
            "Hi75USB/LibUSBTransport.swift",
        ], "not the app itself")
        XCTAssertEqual(Controller.Method.allCases.map(\.rawValue).filter { $0.contains("Palette") }, [
            "setPaletteColour", "resetPaletteColour", "restorePalette",
        ])
    }

    /// Which effects have colours the page may change: what is left without the light off, the four
    /// that choose their own colours, and the game mode.
    func testEffectsWithOwnColoursArePinned() {
        XCTAssertEqual(FirmwareEffects.withOwnColours, [1, 2, 4, 5, 6, 7, 8, 10, 11, 12, 13])
        XCTAssertEqual(FirmwareEffects.withoutColour, [3, 15, 16, 17])
    }

    // MARK: - Who may reach the keyboard, and what may interrupt them

    private func lines(containing text: String) throws -> [String] {
        let sources = try sources().mapValues(code)
        return sources.keys.sorted().flatMap { path in
            sources[path]!.components(separatedBy: "\n").filter { $0.contains(text) }
                .map { path + ": " + $0.trimmingCharacters(in: .whitespaces) }
        }
    }

    /// A transport is opened in one place, which holds the device lock. What the commands and
    /// methods do at run time is checked by `testEveryTransferOfEveryCommandHappensUnderTheLock`.
    func testTransportIsOpenedOnlyUnderTheLock() throws {
        XCTAssertEqual(try lines(containing: "openTransport("), [
            "Hi75Core/KeyboardAccess.swift: func connect() throws -> Transport { try openTransport() }",
        ])
        // The closure itself is not handed around either.
        XCTAssertEqual(Set(try lines(containing: "openTransport").map { $0.components(separatedBy: ":")[0] }), [
            "Hi75Core/CLI.swift", "Hi75Core/Controller.swift", "Hi75Core/KeyboardAccess.swift",
            "Hi75USB/SystemKeyboard.swift",
        ])
        XCTAssertEqual(try lines(containing: "context.openTransport"), [])
        // One factory for the command line and the app; no other module can make a transport.
        XCTAssertEqual(try lines(containing: "LibUSBTransport("), [
            "Hi75USB/SystemKeyboard.swift: private static let openTransport: @Sendable () throws -> Transport = { try LibUSBTransport() }",
        ])
        let transport = try lines(containing: "init(").filter { $0.hasPrefix("Hi75USB/LibUSBTransport.swift") }
        XCTAssertEqual(transport, ["Hi75USB/LibUSBTransport.swift: init() throws {"], "must not be public")
        XCTAssertEqual(try lines(containing: "SystemKeyboard."), [
            "Hi75App/AppDelegate.swift: InstanceLock.acquire(in: SystemKeyboard.supportDirectory, build: build?.text ?? \"\") { id in",
            "Hi75App/KeyboardSide.swift: controller: SystemKeyboard.controller(isCheck: false), access: .full, wireless: wireless, language: language, setup: setup,",
            "Hi75App/KeyboardSide.swift: controller: SystemKeyboard.controller(isCheck: true), access: .readOnly, wireless: nil, language: language, setup: setup,",
            "Hi75App/WirelessSystem.swift: let folder = SystemKeyboard.supportDirectory",
            "Hi75App/main.swift: let preferences = PreferencesStore(directory: SystemKeyboard.supportDirectory)",
            "hi75ctl/main.swift: preferences: PreferencesStore(directory: SystemKeyboard.supportDirectory).load())",
            "hi75ctl/main.swift: let context = SystemKeyboard.commandLineContext(language: language, catchInterrupt: {",
        ])
        // The proof of holding the lock is made in one place, inside the lock.
        XCTAssertEqual(try lines(containing: "Turn("), [
            "Hi75Core/KeyboardAccess.swift: try lock.exclusively { try work(Turn(openTransport: openTransport)) }",
        ])
    }

    /// The page reaches the keyboard through `Controller.handle` and nothing else.
    func testAppExposesOnlyTheController() throws {
        func app(_ text: String) throws -> [String] { try lines(containing: text).filter { $0.hasPrefix("Hi75App") } }
        XCTAssertEqual(try app("controller."), [
            "Hi75AppSupport/BridgeService.swift: let reply = try controller.handle(method: request.method, paramsJSON: request.paramsJSON)",
        ])
        XCTAssertEqual(try app("essageHandler(") + app("content.add("), [
            "Hi75App/WebWindow.swift: content.addScriptMessageHandler(bridge, contentWorld: .page, name: ScriptBridge.name)",
            "Hi75App/WebWindow.swift: content.add(smoke.handler, name: smoke.name)", // errors only, in checks only
        ])
        // Not even by name: what the page may ask for is decided in Hi75Core.
        for method in ["setLighting", "setSleepTimer", "setKnobMode", "restoreBackup", "calibrationSave", "PaletteColour", "restorePalette"] {
            XCTAssertEqual(try app(method), [], method)
            XCTAssertFalse(try lines(containing: method).isEmpty, "control: \(method)")
        }
    }

    func testRealKeyboardUsersDeferSignalsAndNeverCrashOnOutput() throws {
        XCTAssertEqual(try lines(containing: "criticalSection: .").filter { !$0.hasPrefix("Hi75Core/") }, [
            "Hi75USB/SystemKeyboard.swift: criticalSection: .deferringSignals,", // the app
            "Hi75USB/SystemKeyboard.swift: criticalSection: .deferringSignals,", // the command line
        ])
        XCTAssertEqual(try lines(containing: "ignoreClosedPipes()"), [
            "Hi75App/main.swift: ConsoleOutput.ignoreClosedPipes()",
            "Hi75Core/ConsoleOutput.swift: public static func ignoreClosedPipes() { signal(SIGPIPE, SIG_IGN) }",
            "hi75ctl/main.swift: ConsoleOutput.ignoreClosedPipes()",
        ])
        // `FileHandle.write(_:)` raises an exception on a closed pipe; `write(contentsOf:)` throws.
        XCTAssertEqual(try lines(containing: "standardOutput"), [
            "Hi75USB/SystemKeyboard.swift: out: { try ConsoleOutput.write($0, to: .standardOutput) },",
        ])
        XCTAssertEqual(try lines(containing: "print("), [])
    }

    /// Every file under Sources/, not just Swift: a C helper could reach USB too.
    private func sources() throws -> [String: String] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        var result: [String: String] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
            let url = root.appendingPathComponent(path)
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
                url.lastPathComponent != ".DS_Store"
            else { continue }
            result[path] = try String(contentsOf: url, encoding: .utf8)
        }
        return result
    }

    private func matches(_ pattern: String, in text: String) throws -> [String] {
        let regex = try NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map {
            String(text[Range($0.range(at: $0.numberOfRanges - 1), in: text)!])
        }
    }

    // MARK: - Who may delete a backup

    /// Backups are deleted in one place, by one caller, which is reached in three ways. An allowlist of
    /// what is done with files at all, so that a second deleter goes red whatever it uses.
    func testBackupsAreDeletedInOnePlaceOnly() throws {
        // Every use of the file manager goes through `.default`, spelled out, and is one of these.
        let sources = try sources().mapValues(code)
        XCTAssertEqual(try sources.keys.sorted().flatMap { path in
            try matches(#"(.*\bFileManager\b(?!\.default\.\w).*)"#, in: sources[path]!).map { path + ": " + $0 }
        }, [])
        XCTAssertEqual(Set(try sources.values.flatMap { try matches(#"\bFileManager\.default\.(\w+)"#, in: $0) }), [
            "attributesOfItem", "contentsOfDirectory", "fileExists", "homeDirectoryForCurrentUser", // look
            "createDirectory", "moveItem", "removeItem", // change
        ])
        XCTAssertEqual(try lines(containing: ".removeItem("), [
            "Hi75Core/BackupKeeper.swift: defer { try? FileManager.default.removeItem(at: draft) }", // the note, half written
            "Hi75Core/BackupKeeper.swift: try? FileManager.default.removeItem(at: root.appendingPathComponent(entry.id, isDirectory: true))", // the one
            "Hi75Core/PaletteWriter.swift: defer { try? FileManager.default.removeItem(at: draft) }", // the palette, half written
        ])
        XCTAssertEqual(try lines(containing: ".moveItem("), [ // moving away is deleting, too
            "Hi75Core/BackupKeeper.swift: try FileManager.default.moveItem(at: draft, to: target)",
            "Hi75Core/PaletteWriter.swift: try FileManager.default.moveItem(at: draft, to: target)",
        ])
        // The ways around the file manager.
        let others = #"(?<![\w.])(unlink|unlinkat|rmdir|remove|rename|renameat|renamex_np|renameatx_np|removefile|truncate|ftruncate|system|nftw|fopen)\s*\(|\b(trashItem|recycle|replaceItem\w*|NSFileManager|NSFileCoordinator|FileWrapper|createFile)\b"#
        for bad in ["unlink(path)", " rmdir(path)", "Darwin; remove (p)", "NSWorkspace.shared.recycle([url])"] {
            XCTAssertTrue(bad.range(of: others, options: .regularExpression) != nil, "control: \(bad)")
        }
        XCTAssertEqual(sources.filter { $0.value.range(of: others, options: .regularExpression) != nil }.keys.sorted(), ["Hi75Core/WirelessSettingsFile.swift"])
        XCTAssertEqual(try lines(containing: "unlink("), [ // one file by its fixed name, never a folder and never a backup
            "Hi75Core/WirelessSettingsFile.swift: public static func remove(in directory: URL) { _ = unlink(directory.appendingPathComponent(name).path) }",
        ])

        // From the one place up: who calls it, and who sets it off.
        XCTAssertEqual(try lines(containing: "cleanUp("), [
            "Hi75Core/BackupKeeper.swift: if !isCheck { try? cleanUp(sparing: made) }",
            "Hi75Core/BackupKeeper.swift: private func cleanUp(sparing made: Set<String>) throws {",
        ])
        XCTAssertEqual(try lines(containing: "cleaningUp"), [
            "Hi75Core/BackupKeeper.swift: func cleaningUp<T>(after work: () throws -> T) throws -> T {",
            "Hi75Core/CLI+Palette.swift: try backupKeeper.cleaningUp {",
            "Hi75Core/CLI+Write.swift: try backupKeeper.cleaningUp { try context.criticalSection { try runSelfTest(transport) } }",
            "Hi75Core/Controller.swift: return try cleaningUp { try apply(.restore(backup), to: transport) }",
            "Hi75Core/Controller.swift: try keyboard.withDevice { transport in try cleaningUp { try work(transport) } }",
            "Hi75Core/Controller.swift: private func cleaningUp(after work: () throws -> StateReply) throws -> StateReply {",
            "Hi75Core/Controller.swift: return try backupKeeper.cleaningUp {",
        ])
        XCTAssertEqual(try lines(containing: "BackupKeeper("), [
            "Hi75Core/CLI+Write.swift: var backupKeeper: BackupKeeper { BackupKeeper(supportDirectory: context.supportDirectory, isCheck: false) }",
            "Hi75Core/Controller.swift: backupKeeper = BackupKeeper(supportDirectory: supportDirectory, isCheck: isCheck)",
        ])
        // Nor do the writers know of it: nothing is deleted between a backup and the check of its write.
        for file in ["Hi75Core/ConfigWriter.swift", "Hi75Core/PaletteWriter.swift"] {
            XCTAssertEqual(try matches(#"\b(BackupKeeper|BackupRule|OriginalBackup|backupKeeper)\b"#, in: XCTUnwrap(sources[file])), [], file)
        }
        // One number, in one place.
        XCTAssertEqual(try lines(containing: "automaticLimit =").filter { !$0.contains("BackupRule.automaticLimit") }, [
            "Hi75Core/BackupKeeper.swift: static let automaticLimit = 100",
        ])
    }

    func testControlTransfersHappenInOnePlaceOnly() throws {
        let sources = try sources()
        // Positive control: the scan really sees the USB code.
        XCTAssertFalse(sources.values.filter { $0.contains("libusb_open") }.isEmpty)

        let users = sources.filter { $0.value.contains("libusb_control_transfer") }
        XCTAssertEqual(Array(users.keys), ["Hi75USB/LibUSBTransport.swift"])
        for text in users.values {
            XCTAssertEqual(try matches("libusb_control_transfer", in: text).count, 2)
        }
        for banned in [
            "libusb_detach_kernel_driver", "libusb_claim_interface",
            "libusb_interrupt_transfer", "libusb_bulk_transfer",
        ] {
            XCTAssertEqual(sources.filter { $0.value.contains(banned) }.keys.sorted(), [], banned)
        }
    }

    /// An allowlist, so an unforeseen libusb function goes red as well.
    func testOnlyKnownLibusbFunctionsAreUsed() throws {
        let used = Set(try sources().values.flatMap { try matches(#"\blibusb_\w+"#, in: $0) })
        XCTAssertEqual(
            used,
            [
                "libusb_init", "libusb_exit", "libusb_get_device_list", "libusb_free_device_list",
                "libusb_get_device_descriptor", "libusb_device_descriptor", "libusb_open", "libusb_close",
                "libusb_control_transfer", "libusb_error_name",
            ])
    }

    /// No second route to the hardware: IOKit, CoreBluetooth, dynamic lookup, subprocesses.
    func testNoOtherRouteToTheDevice() throws {
        let sources = try sources()
        var imports: [String: Set<String>] = [:]
        for (path, text) in sources {
            imports[path.components(separatedBy: "/")[0], default: []].formUnion(
                try matches(#"^[^/\n]*\bimport[ \t]+(?:(?:struct|class|enum|protocol|func|var|let|typealias)[ \t]+)?(\w+)"#, in: text))
        }
        XCTAssertEqual(imports, [
            "CLibUSB": [],
            "Hi75Core": ["Foundation", "CryptoKit"],
            "Hi75USB": ["Foundation", "CLibUSB", "Hi75Core"],
            "hi75ctl": ["Foundation", "Hi75Core", "Hi75USB"],
            "Hi75AppSupport": ["Foundation", "Hi75Core"],
            // Network: only to cut a check off from the network.
            // IOKit: only one file, whose every IOKit call is pinned further down.
            // ServiceManagement: only for opening the app at login; see `testMacOSIsAskedAboutTheLoginInOnePlace`.
            "Hi75App": ["Foundation", "AppKit", "WebKit", "Network", "IOKit", "ServiceManagement", "Hi75Core", "Hi75USB", "Hi75AppSupport"],
        ])
        XCTAssertEqual(
            sources.filter { $0.value.contains("import IOKit") }.keys.sorted(), ["Hi75App/WirelessHID.swift"])
        for banned in ["dlsym", "dlopen", "_silgen_name", "_cdecl", "Process(", "posix_spawn"] {
            XCTAssertEqual(sources.filter { $0.value.contains(banned) }.keys.sorted(), [], banned)
        }
        XCTAssertEqual(
            sources.filter { $0.value.contains("import CLibUSB") }.keys.sorted(),
            ["Hi75USB/LibUSBTransport.swift", "Hi75USB/USBContext.swift"])
    }

    /// Registering changes something of the user's Mac, and even asking may (see `LoginItem.status`). The
    /// real one is made in one file, for the running app alone, and used after a click or for the page's section.
    func testMacOSIsAskedAboutTheLoginInOnePlace() throws {
        XCTAssertEqual(try sources().filter { $0.value.contains("ServiceManagement") }.keys.sorted(), ["Hi75App/SystemLoginItem.swift"])
        XCTAssertEqual(try lines(containing: "SMAppService").filter { !$0.contains("SMAppServiceErrorDomain") }, [
            "Hi75App/SystemLoginItem.swift: switch SMAppService.mainApp.status {",
            "Hi75App/SystemLoginItem.swift: func register() throws { try naming { try SMAppService.mainApp.register() } }",
            "Hi75App/SystemLoginItem.swift: func unregister() throws { try naming { try SMAppService.mainApp.unregister() } }",
        ])
        XCTAssertEqual(try lines(containing: "SystemLoginItem("), [
            "Hi75App/AppDelegate.swift: menuBar = MenuBarSetting(store: options.isUnattended ? nil : store, loginItem: options.isUnattended ? nil : SystemLoginItem()) { _ in",
        ])
        XCTAssertEqual(try lines(containing: "register()").filter { !$0.contains("func ") }, [
            "Hi75AppSupport/MenuBarSetting.swift: do { if loginItem.status() != .on { try loginItem.register() } } catch { problem = error }",
            "Hi75AppSupport/MenuBarSetting.swift: do { try loginItem.unregister() } catch LoginItemProblem.notRegistered {} catch {",
        ])
        // Set off by the two switches, and the state is asked for by the page. When, is in `MenuBarTests`.
        XCTAssertEqual(try lines(containing: "menuBar.") + lines(containing: ".openAtLogin").filter { $0.contains("Hi75App/") }, [
            "Hi75App/AppDelegate.swift: AppPresence(keepsInMenuBar: menuBar.keepsInMenuBar, hasWindow: window.map { !$0.isClosed } ?? false)",
            "Hi75AppSupport/BridgeService.swift: if let choice { method == .appSetMenuBar ? try menuBar.setKeepInMenuBar(choice.isOn) : try menuBar.setOpenAtLogin(choice.isOn) }",
            "Hi75AppSupport/BridgeService.swift: completion(Self.success(menuBar.state()))",
        ])
    }

    /// The menu is the second one who may set a write off. It hands a message to `BridgeService`, as the page
    /// does, and has nothing else: no controller, no reader, no writer and no request of another kind.
    func testTheMenuHasNoWayOfItsOwn() throws {
        let own = ["Hi75App/MenuBarItem.swift", "Hi75AppSupport/MenuDesk.swift", "Hi75AppSupport/MenuModel.swift"]
        // Who hands messages over, and in whose name.
        XCTAssertEqual(try lines(containing: ".accept(") + lines(containing: " accept("), [
            "Hi75AppSupport/MenuDesk.swift: service.accept([\"method\": method], from: .menu) { reply in",
            "Hi75AppSupport/MenuDesk.swift: service.accept(request.message, from: .menu) { reply in",
            "Hi75AppSupport/BridgeService.swift: accept(messageBody, from: .page, completion: completion)",
            "Hi75AppSupport/BridgeService.swift: func accept(_ messageBody: Any, from caller: WriteNews.Caller, completion: @escaping @Sendable (Reply) -> Void) {",
            // What the menu knows of the service: no more than this and four that only look, see `testTheEntrancesOfTheService`.
            "Hi75AppSupport/MenuDesk.swift: func accept(_ messageBody: Any, from caller: WriteNews.Caller, completion: @escaping @Sendable (BridgeService.Reply) -> Void)",
        ])
        XCTAssertEqual(try lines(containing: ".submit("), ["Hi75App/ScriptBridge.swift: service.submit(message.body, from: sender) { reply in"])
        // What it may ask for with the first of the two is read out of the source, not listed: whatever name
        // of a method stands in a string anywhere in the app has to be one that only reads.
        let app = try appSources()
        func changes(_ method: String) -> Bool { AppMethod(rawValue: method)?.changesKeyboard ?? Controller.changesKeyboard(method) }
        let asked = try own.flatMap { try matches(#"\bask\(\w+, "(\w+)""#, in: XCTUnwrap(app[$0], $0)) }
        XCTAssertEqual(asked.count, try own.flatMap { try matches(#"(\bask\((?!isAgain|_ ))"#, in: app[$0]!) }.count, "each names its method on the spot")
        XCTAssertGreaterThan(asked.count, 1, "control")
        XCTAssertEqual(asked.filter(changes), [])
        let named = try app.flatMap { path, text in try matches(#""(\w+)""#, in: text).filter(changes).map { path + ": " + $0 } }
        XCTAssertEqual(named, [], "the only way to name a writer is a constant, and those are below")
        XCTAssertEqual(try matches(#""(\w+)""#, in: #"ask(current, "setLighting", X.self)"#).filter(changes), ["setLighting"], "control")
        // The constants with the name of a method, and who uses them: for a line of the menu, and to say what failed.
        XCTAssertEqual(try matching(#"\bMethod\.\w+\.rawValue|static (let|var) \w+.*\bMethod\b"#), [
            "Hi75Core/Controller.swift: public static let lightingMethod = Method.setLighting.rawValue",
        ])
        XCTAssertEqual(try matching(#"lightingMethod|AppMethod(\.\w+)+\.rawValue"#).filter { !$0.hasPrefix("Hi75Core/") }, [
            "Hi75AppSupport/MenuDesk.swift: guard method == Controller.lightingMethod else { return failure.message }",
            "Hi75AppSupport/MenuDesk.swift: guard method == AppMethod.bluetoothLighting.rawValue,",
            "Hi75AppSupport/MenuModel.swift: method: Controller.lightingMethod, effectID: state.effectId, shownEffect: state.effectId,",
        ])
        XCTAssertEqual(try matching(#"\bAppMethod\b|\w\)\.rawValue"#).filter { !$0.hasPrefix("Hi75AppSupport/BridgeService.swift") }, [
            "Hi75AppSupport/BluetoothDesk.swift: try remember { $0.running = BluetoothOrder(experiment).rawValue }",
            "Hi75AppSupport/MenuDesk.swift: guard method == AppMethod.bluetoothLighting.rawValue,",
            "Hi75AppSupport/MenuModel.swift: method: (isBluetooth ? AppMethod.bluetoothLighting : .receiverLighting).rawValue, effectID: config.effectId, shownEffect: shown,",
        ])
        // All that the menu can ask for, put together from those lines.
        let written = try own.flatMap { try matches(#"[ (]\.(\w+)\)\.rawValue"#, in: app[$0]!) + matches(#"\bAppMethod\.(\w+)"#, in: app[$0]!) }
        XCTAssertEqual(Set(asked + written + [Controller.lightingMethod]), ["status", "readState", "setLighting", "receiverLighting", "bluetoothLighting"])
        // And with the second: a request is made in two places, both for a line of the menu, however it is spelled.
        XCTAssertEqual(try matching(#"LightingRequest"#), [
            "Hi75AppSupport/MenuDesk.swift: public func pick(_ request: LightingRequest) {",
            "Hi75AppSupport/MenuModel.swift: public struct LightingRequest: Equatable, Sendable {",
            "Hi75AppSupport/MenuModel.swift: case change(LightingRequest)",
            "Hi75AppSupport/MenuModel.swift: func offers(_ request: LightingRequest) -> Bool {",
        ])
        XCTAssertEqual(try matching(#"\b(init|Self)\(method:"#), [
            "Hi75AppSupport/MenuModel.swift: action: id == controls.effectID || controls.missing.contains(id) ? .none : .change(.init(method: controls.method, params: [\"effectId\": id])))",
            "Hi75AppSupport/MenuModel.swift: action: level == current ? .none : .change(.init(method: controls.method, params: [\"effectId\": effect, \"brightness\": level])))",
        ])
        XCTAssertEqual(try block("Hi75AppSupport/MenuModel.swift", "public struct LightingRequest: Equatable, Sendable {"), [
            "let method: String", "let params: [String: Int]", "var message: [String: Any] { [\"method\": method, \"params\": params] }",
        ], "no request that is there already")
        XCTAssertEqual(try block("Hi75AppSupport/MenuDesk.swift", "protocol MenuService: AnyObject, Sendable {"), [
            "func accept(_ messageBody: Any, from caller: WriteNews.Caller, completion: @escaping @Sendable (BridgeService.Reply) -> Void)",
            "func menuWireless() -> (state: WirelessStateReply, age: TimeInterval?)", "func menuOpened(isAgain: Bool, completion: @escaping @Sendable () -> Void)",
            "func menuClosed()", "func menuObstacle() -> MenuObstacle?",
        ], "all that it has of the service")
        XCTAssertEqual(try matching(#"\.pick\("#), ["Hi75App/MenuBarItem.swift: case .change(let request): desk.pick(request)"])
        // Every file of the app that knows anything a write is made of, and what. A new file, and a new word in
        // an old one, is not in this list. The menu's own three are not in it at all.
        XCTAssertEqual(app.mapValues(writeWords).filter { !$0.value.isEmpty }, [
            // The bridge itself, whose entrances are pinned below, and where it is put together.
            "Hi75AppSupport/BridgeService.swift": ["controller", "WirelessMonitor", "perform(", "OverBluetooth("],
            "Hi75App/KeyboardSide.swift": ["controller", "WirelessMonitor"],
            "Hi75App/WirelessSystem.swift": ["WirelessMonitor"],
            // It tells the reader whether the window is seen.
            "Hi75App/WebWindow.swift": ["WirelessMonitor"],
            // The one owner of the link, and the link.
            "Hi75AppSupport/WirelessMonitor.swift": ["WirelessMonitor", "perform(", "OverBluetooth(", "Writer", "withReceiver", "withChannel"],
            "Hi75App/WirelessHID.swift": ["Writer", "Packet", "withReceiver", "withChannel"],
            "Hi75App/HIDProbe.swift": ["Packet"],
            // The writers, their books, and the parts of a reply. Each is pinned in its own tests.
            "Hi75AppSupport/BluetoothCensus.swift": ["Packet"], "Hi75AppSupport/BluetoothConfig.swift": ["Packet"],
            "Hi75AppSupport/BluetoothDesk.swift": ["perform(", "Writer", "Packet"], "Hi75AppSupport/BluetoothKnown.swift": ["Packet"],
            "Hi75AppSupport/BluetoothLab.swift": ["Packet"], "Hi75AppSupport/BluetoothLighting.swift": ["Packet"],
            "Hi75AppSupport/BluetoothWriter.swift": ["Writer", "Packet"], "Hi75AppSupport/ReceiverConfig.swift": ["Packet"],
            "Hi75AppSupport/ReceiverDesk.swift": ["perform(", "Writer"], "Hi75AppSupport/ReceiverJournal.swift": ["Packet"],
            "Hi75AppSupport/ReceiverLab.swift": ["Packet"], "Hi75AppSupport/ReceiverWriter.swift": ["Writer", "Packet"],
            "Hi75AppSupport/WirelessLog.swift": ["Packet"], "Hi75AppSupport/WirelessRead.swift": ["Packet"], "Hi75AppSupport/WirelessReading.swift": ["Packet"],
        ])
        XCTAssertEqual(writeWords("let x = controller.handle(method: m); link.withReceiver { ReceiverWriter($0) }"), ["controller", "withReceiver", "Writer"], "control")
    }

    /// The words of `testTheMenuHasNoWayOfItsOwn`, as whole names where they are names.
    private func writeWords(_ text: String) -> Set<String> {
        Set(["controller", "WirelessMonitor", "perform(", "OverBluetooth(", "Writer", "Packet", "withReceiver", "withChannel"].filter { word in
            word == "controller" ? text.range(of: #"\bcontroller\b(?!:.*WK)"#, options: .regularExpression) != nil : text.contains(word)
        })
    }

    /// The lines of a type, from the one that opens it to its end.
    private func block(_ path: String, _ head: String) throws -> [String] {
        let text = code(try XCTUnwrap(sources()[path])), start = try XCTUnwrap(text.range(of: head + "\n"), head)
        return text[start.upperBound...].components(separatedBy: "\n}")[0].components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// One place for what the pages keep, for everybody and always: a second one, or one that depends on
    /// something, is another line here. The other two are for a check, which is to leave nothing.
    func testThePagesKeepTheirDataInOnePlace() throws {
        XCTAssertEqual(try matching(#"[wW]ebsiteDataStore|\bownStore"#), [
            "Hi75App/WebWindow.swift: private static let ownStore = UUID(uuidString: \"7C1B0F52-93C4-4B7A-9A5E-2D6A7C75C075\")!",
            "Hi75App/WebWindow.swift: configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.ownStore)",
            "Hi75App/WebWindow.swift: configuration.websiteDataStore = .nonPersistent()",
            "Hi75App/WebWindow.swift: configuration.websiteDataStore.proxyConfigurations = [",
        ])
        let window = code(try XCTUnwrap(sources()["Hi75App/WebWindow.swift"]))
        XCTAssertTrue(window.contains("        let configuration = WKWebViewConfiguration()\n        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.ownStore)\n        configuration.setURLSchemeHandler("), "under no condition")
        XCTAssertEqual(window.components(separatedBy: "if let smoke {")[1].components(separatedBy: "\n        }\n")[0].components(separatedBy: "ebsiteDataStore").count - 1, 2)
    }

    /// `path: line` of the code that a pattern is found in, without comments.
    private func matching(_ pattern: String) throws -> [String] {
        try sources().sorted { $0.key < $1.key }.flatMap { path, text in
            code(text).components(separatedBy: "\n").filter { $0.range(of: pattern, options: .regularExpression) != nil }
                .map { path + ": " + $0.trimmingCharacters(in: .whitespaces) }
        }
    }
    private func appSources() throws -> [String: String] {
        let found = try sources().filter { $0.key.hasPrefix("Hi75App/") || $0.key.hasPrefix("Hi75AppSupport/") }.mapValues(code)
        XCTAssertGreaterThan(found.count, 40, "control")
        return found
    }

    /// No notification, and nothing that goes off by itself but what is listed.
    func testNothingComesUpOrGoesOffByItself() throws {
        let banned = #"UNUserNotification|UserNotifications|\bTimer\b|NSUserNotification|afterDelay:|RunLoop\.(main|current)|CFRunLoop(Timer|AddTimer)|\.schedule\(after"#
        XCTAssertEqual(try matching(banned), [])
        for planted in ["import UserNotifications", "UNUserNotificationCenter.current()", "Timer.scheduledTimer(withTimeInterval: 1", "let t: Timer?", "perform(#selector(x), with: nil, afterDelay: 30)", "RunLoop.main.add(t, forMode: .common)", "RunLoop.current.perform { }", "CFRunLoopAddTimer(a, b, c)", "queue.schedule(after: x) { }"] {
            XCTAssertNotNil(code(planted).range(of: banned, options: .regularExpression), "control: \(planted)")
        }
        XCTAssertEqual(try matching(#"\bTask\b.*\.sleep|\bsleep\((until|nanoseconds)|Clock\(\)"#), [
            "Hi75App/HIDProbe.swift: try? await Task.sleep(for: .seconds(options.listenSeconds))",
            "Hi75App/HIDProbe.swift: try? await Task.sleep(for: .seconds(read.replySeconds))",
            "Hi75App/SmokeRunner.swift: private func pause(_ seconds: TimeInterval) async { try? await Task.sleep(for: .seconds(seconds)) }",
        ], "the two checks, and nothing of the app that runs")
        XCTAssertEqual(try matching(#"asyncAfter|makeTimerSource|asyncRepeating"#), [
            "Hi75App/AppDelegate.swift: DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }",
            "Hi75App/AppDelegate.swift: DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [self] in takeOver(from: processID, until: deadline) }",
            "Hi75App/HIDProbe.swift: DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(limit)) { [recorder] in",
            // An open menu says that it is old; see `testAnOpenMenuGrowsOld`.
            "Hi75App/MenuBarItem.swift: service: service, later: { seconds, work in DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { work() } },",
            "Hi75App/SmokeRunner.swift: DispatchQueue.main.asyncAfter(deadline: .now() + Self.totalLimit) { [self] in",
            "Hi75App/WebWindow.swift: DispatchQueue.main.asyncAfter(deadline: .now() + Self.longestWait) { end(false) }",
            // The one that looks for the keyboard; its paces are in `WirelessTests`.
            "Hi75AppSupport/WirelessMonitor.swift: let source = timer ?? DispatchSource.makeTimerSource(queue: queue)",
        ])
    }

    private struct Member { let name: String; let isPrivate: Bool; var text: String }

    /// The declarations in the body of a type: each begins at four spaces, and what follows deeper belongs to
    /// it. An attribute on a line of its own belongs to the next one.
    private func members(of body: String) -> [Member] {
        let body = body.replacingOccurrences(of: #"(?m)^    (@\w+(\([^)]*\))?)[ ]*\n[ ]+"#, with: "    $1 ", options: .regularExpression)
        return body.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.reduce(into: []) { found, line in
            guard line.range(of: #"^    [^ })]"#, options: .regularExpression) != nil else {
                if !found.isEmpty { found[found.count - 1].text += "\n" + line }
                return
            }
            let name = (try? matches(#"\b(?:func|var|let|enum|typealias|struct|class|case|subscript|actor)\s+(\w+)"#, in: line).first) ?? (line.contains("init(") ? "init" : line)
            found.append(Member(name: name, isPrivate: line.range(of: #"^    ((@\w+|nonisolated)(\([^)]*\))? )*private "#, options: .regularExpression) != nil, text: line))
        }
    }

    /// The names of those from which a request can be run, by way of however many others.
    private func reaching(_ members: [Member]) -> Set<String> {
        let ways = #"\brun\w*\(|BridgeRequest|\bwrite\(|OverBluetooth\(|perform\(|controller\.|\.handle\("#
        func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        // What stands in quotes calls nothing, and a type of its own has no service to run anything on.
        let members = members.filter { !has($0.text, #"^    ((private|public) )*(struct|enum|typealias) "#) }
            .map { Member(name: $0.name, isPrivate: $0.isPrivate, text: $0.text.replacingOccurrences(of: #""[^"\n]*""#, with: "", options: .regularExpression)) }
        var found = Set(members.filter { has($0.text, ways) }.map(\.name))
        while true {
            let more = members.filter { member in !found.contains(member.name) && found.contains { has(member.text, #"(?<![.\w])(self\??\.|Self\.)?\#($0)\b(?!:)"#) } }.map(\.name)
            if more.isEmpty { return found }
            found.formUnion(more)
        }
    }

    /// Everything of `BridgeService` that somebody else can call. `accept` is the one that runs a request; the
    /// others have a reason to be here, and no way to `run` or to a request.
    func testTheEntrancesOfTheService() throws {
        let source = code(try XCTUnwrap(sources()["Hi75AppSupport/BridgeService.swift"]))
        let start = try XCTUnwrap(source.range(of: "public final class BridgeService: Sendable {\n"))
        let body = String(source[start.upperBound...].components(separatedBy: "\n}\n")[0])
        let members = members(of: body)
        let reaching = reaching(members)
        let open = members.filter { !$0.isPrivate }
        let reasons = [
            "Reply": "a type", "Access": "a type; what a check may ask for",
            "init": "takes its parts and calls none",
            "submit": "the page, checked for being the page",
            "accept": "runs a request",
            "menuObstacle": "looks at three flags", "isWriting": "looks at a count",
            "isBusy": "looks at the same and at what the page said", "pageIsGone": "forgets what the page said", "observePage": "who is told when the page says something",
            "observeWrites": "who is told of a write",
            "menuWireless": "what was read last", "menuOpened": "may set off a read, by the rules of all reads", "menuClosed": "takes that back",
            "close": "ends it",
        ]
        XCTAssertEqual(open.map(\.name).sorted(), reasons.keys.sorted())
        XCTAssertGreaterThan(members.count, 30, "control: the private ones are walked, too")
        XCTAssertEqual(open.filter { reaching.contains($0.name) }.map(\.name), ["submit", "accept"], "control: those two do")
        // The same with a way that is hidden behind two private ones, and with an attribute before it.
        let planted = """
                @objc public func peek() { one() }
                private func one() { two() }
                @inline(never)
                private func two() {
                    run(x)
                }
                public func other() -> Bool { false }

            """
        let more = self.members(of: planted + body)
        XCTAssertEqual(more.filter { !$0.isPrivate }.map(\.name).filter(self.reaching(more).contains), ["peek", "submit", "accept"])
        XCTAssertEqual(more.filter { !$0.isPrivate }.count, open.count + 2)
        XCTAssertEqual(open.flatMap { (try? matches(#"wireless\??\.(\w+)"#, in: $0.text)) ?? [] }.sorted(), ["menuClosed", "menuOpened", "menuSnapshot", "stop", "whenNothingIsWritten"])
        // Nor is there more of it anywhere else.
        XCTAssertEqual(try matching(#"extension BridgeService\b"#), ["Hi75AppSupport/MenuDesk.swift: extension BridgeService: MenuService {}"])
    }

    // MARK: - The wireless keyboard: `--hid-probe`, and the reader of the app

    func testWirelessRequestsAreTheTwoReads() throws {
        XCTAssertEqual(Set(WirelessRead.allCases.map(\.rawValue)), [0x4A, 0x44])
        XCTAssertEqual(WirelessRead.allCases.count, 2)
        for byte in UInt8.min...UInt8.max { XCTAssertEqual(WirelessRead(rawValue: byte) != nil, [0x4A, 0x44].contains(byte), Hex.byte(byte)) }
        // What reaches the wire, whole.
        XCTAssertEqual(WirelessFrame.request(.battery), [0x13, 0x4A, 0x01] + [UInt8](repeating: 0, count: 16) + [0x5E])
        XCTAssertEqual(WirelessFrame.request(.config), [0x13, 0x44, 0x01] + [UInt8](repeating: 0, count: 16) + [0x58])
        // One function makes frames, and takes nothing but one of the two.
        XCTAssertEqual(try lines(containing: "func request("), [
            "Hi75AppSupport/WirelessRead.swift: public static func request(_ read: WirelessRead) -> [UInt8] {",
        ])
    }

    /// Three transfers to a wireless device in the whole package: one sends one of the two reads, one a
    /// packet of a config write to a device that proved to be the receiver, and one a packet of another
    /// type to a device that proved to be the keyboard over Bluetooth.
    func testThreeCallSitesSendToAWirelessDevice() throws {
        let sources = try sources().mapValues(code)
        // Called or passed on; the probe also names it in two texts of its report.
        let calls = try sources.flatMap { path, text in try matches(#"\bIOHIDDeviceSetReport\w*\b(?!: if | returned )"#, in: text).map { _ in path } }
        XCTAssertEqual(calls, ["Hi75App/WirelessHID.swift", "Hi75App/WirelessHID.swift", "Hi75App/WirelessHID.swift"])
        let hid = try XCTUnwrap(sources["Hi75App/WirelessHID.swift"])
        let bodies = hid.components(separatedBy: "\n        func send(").dropFirst().prefix(3).map {
            $0.components(separatedBy: "\n        }")[0].components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        XCTAssertEqual(bodies, [
            [
                "_ read: WirelessRead) -> Int32 {",
                "let frame = WirelessFrame.request(read)",
                "return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(WirelessFrame.reportNumber), frame, frame.count)",
            ],
            [
                "_ packet: ReceiverPacket) -> Int32 {",
                "guard receiver != nil else { return kIOReturnNotPermitted }",
                "return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(WirelessFrame.reportNumber), packet.frame, packet.frame.count)",
            ],
            [
                "_ packet: BluetoothPacket) -> Int32 {",
                "guard bluetooth != nil else { return kIOReturnNotPermitted }",
                "return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(WirelessFrame.reportNumber), packet.frame, packet.frame.count)",
            ],
        ])
        // Who has it send something.
        XCTAssertEqual(try lines(containing: ".send(").filter { !$0.hasPrefix("Hi75Core") && !$0.hasPrefix("Hi75USB") && !$0.hasPrefix("hi75ctl") }, [
            "Hi75App/HIDProbe.swift: let status = HIDProbeReport.Status(listener.device.send(read))",
            "Hi75App/WirelessHID.swift: func send(_ read: WirelessRead) -> Int32 { device.send(read) }",
            "Hi75App/WirelessHID.swift: func send(_ packet: ReceiverPacket) -> Int32 { device.send(packet) }",
            "Hi75App/WirelessHID.swift: func send(_ packet: BluetoothPacket) -> Int32 { device.send(packet) }",
            // The other writer, the sole caller of the other packet sender.
            "Hi75AppSupport/BluetoothWriter.swift: let status = channel.send(packet)",
            "Hi75AppSupport/ReceiverRead.swift: log(.requested(.config, status: channel.send(.config)))",
            // The writer, the sole caller of the packet sender.
            "Hi75AppSupport/ReceiverWriter.swift: log(.packetSent(packet, send: report.sends, status: channel.send(packet)))",
            "Hi75AppSupport/WirelessReading.swift: log(.requested(read, status: channel.send(read)))",
        ])
        // An allowlist, so any other way to reach a device goes red as well.
        XCTAssertEqual(Set(try sources.values.flatMap { try matches(#"\b(IO[A-Z]\w+)\s*\("#, in: $0) }), [
            "IOHIDCheckAccess", "IOHIDRequestAccess",
            "IOServiceMatching", "IOServiceGetMatchingServices", "IOIteratorNext", "IOObjectRelease", "IORegistryEntryCreateCFProperties",
            "IORegistryEntryGetRegistryEntryID", // looks up a number the system gave the device; see `ReceiverConnection`
            "IOHIDDeviceCreate", "IOHIDDeviceGetProperty", "IOHIDDeviceOpen", "IOHIDDeviceClose",
            "IOHIDDeviceRegisterInputReportCallback", "IOHIDDeviceScheduleWithRunLoop", "IOHIDDeviceUnscheduleFromRunLoop",
            "IOHIDDeviceSetReport", "IOOptionBits",
        ])
    }

    /// The wired keyboard is looked up and nothing else is done with it. The running app opens the
    /// keyboard over Bluetooth and the readable interface of the receiver.
    func testOnlyTheBluetoothKeyboardAndTheReceiverAreOpenedByTheReader() throws {
        for isReadable in [true, false] {
            for product in [nil, 0xFA07, 0xFA09, 0x010C] {
                let isOurs = isReadable && [0xFA07, 0xFA09].contains(product)
                for vendor in 0...0xFFFF {
                    XCTAssertEqual(
                        WirelessTarget.mayOpen(vendorID: vendor, productID: product, isReadable: isReadable, for: .probe), vendor == 0x3554, "\(vendor)")
                    XCTAssertEqual(
                        WirelessTarget.mayOpen(vendorID: vendor, productID: product, isReadable: isReadable, for: .liveReader),
                        vendor == 0x3554 && isOurs, "\(vendor)")
                }
            }
            for product in 0...0xFFFF {
                XCTAssertEqual(
                    WirelessTarget.mayOpen(vendorID: 0x3554, productID: product, isReadable: isReadable, for: .liveReader),
                    isReadable && (product == 0xFA07 || product == 0xFA09), "\(product)")
            }
        }
        for purpose in WirelessTarget.Purpose.allCases {
            for product in [0xFA07, 0xFA09] { XCTAssertFalse(WirelessTarget.mayOpen(vendorID: nil, productID: product, isReadable: true, for: purpose)) }
        }

        XCTAssertEqual(try lines(containing: "USBDeviceID.wired").filter { $0.hasPrefix("Hi75App") }, [
            "Hi75App/WirelessHID.swift: let wired = USBDeviceID.wired",
        ])
        XCTAssertEqual(try lines(containing: "wired.").filter { $0.hasPrefix("Hi75App") }, [
            "Hi75App/WirelessHID.swift: return services(vendorID: wired.vendor, productID: wired.product).found.count",
        ])
        // The number itself, in whatever notation, is in the device list of Hi75Core and nowhere else.
        let users = try sources().filter { try !matches(#"(?i)(0x0*258a|\b9610)\b"#, in: code($0.value)).isEmpty }.keys
        XCTAssertEqual(users.sorted(), ["Hi75Core/USBDeviceID.swift"])

        // The one place that opens a device asks `mayOpen` first; the two that use it say what for.
        XCTAssertEqual(try sources().keys.sorted().flatMap { path in
            try matches(#"\b(IOHIDDeviceCreate\(|WirelessTarget\.mayOpen\(|IOHIDDeviceOpen\()"#, in: code(XCTUnwrap(sources()[path]))).map { path + ": " + $0 }
        }, [
            "Hi75App/WirelessHID.swift: IOHIDDeviceCreate(", "Hi75App/WirelessHID.swift: WirelessTarget.mayOpen(",
            "Hi75App/WirelessHID.swift: IOHIDDeviceOpen(",
        ])
        XCTAssertEqual(try lines(containing: "WirelessHID.Device("), [
            "Hi75App/HIDProbe.swift: let device = try WirelessHID.Device(item.service, info: item.info, for: .probe) { [weak self] report in",
            "Hi75App/WirelessHID.swift: let device = try WirelessHID.Device(service, info: info, for: .liveReader) { [unowned inbox] in",
        ])
        // Without the permission, opening would make macOS ask for it.
        let hid = code(try XCTUnwrap(sources()["Hi75App/WirelessHID.swift"]))
        let channel = try XCTUnwrap(hid.components(separatedBy: "private func withDevice<T>").dropFirst().first)
        XCTAssertEqual(
            try matches(#"(guard access\(\) == \.granted else \{ return \.failure\(\.notGranted\) \}|WirelessHID\.Device\()"#, in: channel),
            ["guard access() == .granted else { return .failure(.notGranted) }", "WirelessHID.Device("])
    }

    /// One filter decides which reports are looked at, and everything received passes through it.
    func testOneFilterForInputReports() throws {
        XCTAssertEqual(try lines(containing: "VendorReportFilter.").filter { !$0.contains("///") }, [
            "Hi75App/WirelessHID.swift: onReport(VendorReportFilter.bytesToKeep(of: report, id: id, loggable: loggable).map(Report.vendor) ?? .other(id: id))",
            "Hi75AppSupport/WirelessDevice.swift: public var loggable: Set<UInt8> { VendorReportFilter.loggableInputs(descriptor: fields, system: systemFields) }",
        ])
        XCTAssertEqual(try lines(containing: "UnsafeBufferPointer").filter { $0.hasPrefix("Hi75App") }, [
            "Hi75App/WirelessHID.swift: .receive(UnsafeBufferPointer(start: report, count: length), id: id)",
            "Hi75App/WirelessHID.swift: private func receive(_ report: UnsafeBufferPointer<UInt8>, id: UInt32) {",
        ])
    }

    /// The key state of the Mac is read as times and yes or no. No event is listened to or made.
    func testKeysAreOnlyAskedWhetherTheyAreAtRest() throws {
        let sources = try sources().mapValues(code)
        let users = try sources.filter { try !matches(#"\b(CGEvent\w*)"#, in: $0.value).isEmpty }.keys.sorted()
        XCTAssertEqual(users, ["Hi75App/WirelessSystem.swift"])
        let text = try XCTUnwrap(sources["Hi75App/WirelessSystem.swift"])
        XCTAssertEqual(Set(try matches(#"\b(CGEvent\w*(?:\.\w+)?)"#, in: text)), [
            "CGEventSource.secondsSinceLastEventType", "CGEventSource.flagsState", "CGEventSource.keyState",
            "CGEventType", "CGEventType.keyDown", "CGEventFlags",
        ])
        for banned in ["addGlobalMonitorForEvents", "CGRequestListenEventAccess", "CGRequestPostEventAccess", "AXIsProcessTrusted"] {
            XCTAssertEqual(sources.filter { $0.value.contains(banned) }.keys.sorted(), [], banned)
        }
    }

    /// There is no reader in a check, in the probe, or on the command line.
    func testTheReaderIsMadeInTheRunningAppOnly() throws {
        XCTAssertEqual(try lines(containing: "WirelessMonitor("), [
            "Hi75App/WirelessSystem.swift: return WirelessMonitor(link: SystemWirelessLink(), desk: desk, keys: SystemKeyActivity(), log: { log.append($0, at: $1) })",
        ])
        XCTAssertEqual(try lines(containing: "WirelessSystem.monitor"), [
            "Hi75App/KeyboardSide.swift: let wireless = WirelessSystem.monitor(experiments)",
        ])
        // Which is the side of the running app. One each, whatever becomes of the windows.
        XCTAssertEqual(try lines(containing: "BridgeService(").filter { !$0.contains("init") }, Array(repeating: "Hi75App/KeyboardSide.swift: service: BridgeService(", count: 2))
        XCTAssertEqual(try lines(containing: "KeyboardSide {"), [
            "Hi75App/KeyboardSide.swift: struct KeyboardSide {", "Hi75App/KeyboardSide.swift: ) -> KeyboardSide {",
            "Hi75App/KeyboardSide.swift: static func check(language: LanguageSetting, setup: SetupSetting) -> KeyboardSide {",
        ])
        XCTAssertEqual(try matching(#"\.(running|check)\("#).filter { $0.hasPrefix("Hi75App/") }, [ // no other module knows the type
            "Hi75App/AppDelegate.swift: keyboard = .running(language: language, setup: setup, experiments: experiments, menuBar: menuBar) { [weak self] in",
            "Hi75App/SmokeRunner.swift: keyboard = .check(language: language, setup: setup)",
        ])
        XCTAssertEqual(try lines(containing: "SystemWirelessLink"), [
            "Hi75App/WirelessHID.swift: struct SystemWirelessLink: WirelessLink {",
            "Hi75App/WirelessSystem.swift: return WirelessMonitor(link: SystemWirelessLink(), desk: desk, keys: SystemKeyActivity(), log: { log.append($0, at: $1) })",
        ])
        // The probe never makes a window, and nothing in the package but these two knows IOKit.
        XCTAssertEqual(try lines(containing: "WirelessHID.").filter {
            !$0.hasPrefix("Hi75App/HIDProbe.swift") && !$0.hasPrefix("Hi75App/WirelessHID.swift")
        }, [])
        XCTAssertFalse(try lines(containing: "WirelessHID.").isEmpty, "control")
        XCTAssertEqual(try lines(containing: "WebWindow("), [
            "Hi75App/AppDelegate.swift: let window = window ?? WebWindow(",
            "Hi75App/SmokeRunner.swift: page = WebWindow(keyboard: keyboard, language: language, setup: setup, smoke: (Self.errorHook, self, Self.handlerName))",
        ])
        // What the receiver's writer needs, its journal and its memory, is made with the reader, and a
        // setting without a store cannot be switched on; see `ReceiverTests`.
        XCTAssertEqual(try lines(containing: "ReceiverDesk("), ["Hi75App/WirelessSystem.swift: let desk = ReceiverDesk(directory: folder, setting: experiments)"])
        XCTAssertEqual(try lines(containing: "ReceiverJournal("), ["Hi75AppSupport/ReceiverDesk.swift: journal = ReceiverJournal(directory: directory)"])
        XCTAssertEqual(try lines(containing: "LabStore("), ["Hi75AppSupport/ReceiverDesk.swift: store = LabStore(directory: directory)"])
        XCTAssertEqual(try lines(containing: "ExperimentsSetting("), [
            "Hi75App/AppDelegate.swift: experiments = ExperimentsSetting(store: options.isUnattended ? nil : store)",
        ])
        XCTAssertFalse(code(try XCTUnwrap(sources()["Hi75App/HIDProbe.swift"])).contains("WebWindow"))
    }

    /// macOS asks the user for the permission after a click in the app, or in `--hid-probe`, which a
    /// person starts for that; nowhere else. Every step of the way is listed, from the system call up.
    func testThePermissionIsAskedForOnlyByTheUser() throws {
        XCTAssertEqual(try lines(containing: "IOHIDRequestAccess"), [
            "Hi75App/WirelessHID.swift: static func requestAccess() -> Bool { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }",
        ])
        XCTAssertEqual(try lines(containing: "requestAccess()"), [
            "Hi75App/HIDProbe.swift: let answer = WirelessHID.requestAccess()",
            "Hi75App/WirelessHID.swift: static func requestAccess() -> Bool { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }",
            "Hi75App/WirelessHID.swift: func requestAccess() -> Bool { WirelessHID.requestAccess() }",
            "Hi75AppSupport/WirelessMonitor.swift: func requestAccess() -> Bool",
            "Hi75AppSupport/WirelessMonitor.swift: note(.accessRequested(granted: link.requestAccess()))",
        ])
        XCTAssertEqual(try lines(containing: "askForAccess"), [
            "Hi75AppSupport/BridgeService.swift: case .wirelessAskForAccess: wireless.askForAccess()",
            "Hi75AppSupport/WirelessMonitor.swift: public func askForAccess() {",
        ])
        // The page's side, two click handlers, is checked by check.mjs.
        XCTAssertEqual(try lines(containing: "irelessAskForAccess"), [
            "Hi75App/SmokeRunner.swift: wirelessActions: Object.fromEntries(await Promise.all(['wirelessRefresh', 'wirelessAskForAccess', 'wirelessOpenSettings'].map(",
            "Hi75AppSupport/BridgeService.swift: case wirelessRefresh, wirelessAskForAccess, wirelessOpenSettings",
            // The list of what may not write.
            "Hi75AppSupport/BridgeService.swift: .labSetBluetoothLighting, .bluetoothLightingReview, .wirelessRefresh, .wirelessAskForAccess, .wirelessOpenSettings,",
            "Hi75AppSupport/BridgeService.swift: case .wirelessAskForAccess: wireless.askForAccess()",
        ])
    }

    /// The page can have the app start anew, and nothing else be started. The old one then quits the
    /// usual way, which waits for a write in progress.
    func testOnlyTheAppItselfIsStartedAndOnlyOnRequest() throws {
        XCTAssertEqual(try lines(containing: "openApplication("), [
            "Hi75App/AppDelegate.swift: NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in",
        ])
        XCTAssertEqual(try lines(containing: "reopen()"), [
            // A window was asked for and the app on the disk is another one; at once, or after the write.
            "Hi75App/AppDelegate.swift: if !isNewStartDue { reopen() }",
            "Hi75App/AppDelegate.swift: private func reopen() {",
            "Hi75AppSupport/BridgeService.swift: reopen()",
        ])
        XCTAssertEqual(try lines(containing: "NSApp.terminate("), [
            "Hi75App/AppDelegate.swift: NSApp.terminate(nil)", // another build was started, and says so
            "Hi75App/AppDelegate.swift: guard hasFailed else { return NSApp.terminate(nil) }",
            "Hi75App/MenuBarItem.swift: case .quit: NSApp.terminate(nil)",
        ])
        // The page's side, one click handler, is checked by check.mjs.
        XCTAssertEqual(try lines(containing: "reopenApp"), [
            "Hi75AppSupport/BridgeService.swift: case reopenApp",
            "Hi75AppSupport/BridgeService.swift: .setLanguage, .saveSetup, .reopenApp, .appState, .appSetMenuBar, .appSetOpenAtLogin, .pageBusy: false",
            "Hi75AppSupport/BridgeService.swift: if method == .reopenApp {",
            "Hi75AppSupport/BridgeService.swift: case .wirelessState, .setLanguage, .saveSetup, .reopenApp, .labSetWrites, .labRun, .receiverLighting, .labSetBluetoothWrites, .labBluetoothRun, .labSetBluetoothLighting,",
        ])
    }

    /// Writing needs a `ValidatedConfig`, and that needs a block of 128 bytes. What was read over
    /// Bluetooth stays inside a type that gives out single numbers.
    func testAPartialConfigCannotReachAWriter() throws {
        let text = code(try XCTUnwrap(sources()["Hi75AppSupport/WirelessReading.swift"]))
        let start = try XCTUnwrap(text.range(of: "public struct PartialWirelessConfig: Equatable, Sendable {"))
        let body = text[start.upperBound...].components(separatedBy: "\n}")[0]
        XCTAssertEqual(
            try matches(#"^ {4}((?:\S.*\b)?(?:var|let|func|init|subscript)\b.*)$"#, in: body).map { $0.components(separatedBy: " {")[0] }, [
                "static let packetCount = 10",
                "private var parts: [Int: [UInt8]] = [:]", "private var contradicted: Set<Int> = []",
                "init()", "init(_ block: ReceiverBlock)", "init(_ known: BluetoothKnown)", "mutating func add(_ frame: [UInt8]) -> Bool",
                "public var packets: [Int]", "var bytesForTheLog: LoggedBytes", "var holdsSettings: Bool", "private func byte(_ offset: Int) -> Int?",
                "public var debounce: Int?", "public var gameFlag: Int?", "public var effectID: Int?",
                "public var sleepTimer: Int?", "public var knobMode: Int?", "public var osMode: Int?", "public var currentSlot: Slot?",
            ])
        XCTAssertEqual(try sources().values.flatMap { try matches(#"\b((?:struct|extension)\s+PartialWirelessConfig\b[^{]*)"#, in: code($0)) }, [
            "struct PartialWirelessConfig: Equatable, Sendable ",
        ])
        // Nor does the writer for the receiver get one: a block comes out of `ReceiverAssembly` alone,
        // see `testABlockForTheReceiverComesFromTheReceiver`.
        XCTAssertEqual(try lines(containing: "PartialWirelessConfig").filter { $0.contains("/Receiver") }, [
            "Hi75AppSupport/ReceiverConfig.swift: static let packetCount = PartialWirelessConfig.packetCount",
            "Hi75AppSupport/ReceiverRead.swift: private(set) var partial = PartialWirelessConfig()",
        ])
        // What it gives the log is text, made in the one place that sees the parts.
        XCTAssertEqual(
            try matches(#"struct LoggedBytes: Equatable, Sendable \{\s*(let text: String\s*fileprivate init\(_ parts: \[Int: \[UInt8\]\]\)) \{"#, in: text).count, 1)
        XCTAssertEqual(try lines(containing: "LoggedBytes(").count + lines(containing: ".bytesForTheLog").count, 2)
        XCTAssertEqual(try lines(containing: ".partial"), [
            "Hi75AppSupport/ReceiverRead.swift: _ = read.partial.add(frame)",
            "Hi75AppSupport/WirelessReading.swift: if read.attempts.contains(where: { !$0.isEmpty }) { reading.config = read.partial }",
        ])
        // Hi75Core, which holds the writers, does not know the type (its imports are pinned above),
        // and the app does not know theirs.
        for type in ["ValidatedConfig", "ValidatedPalette", "ConfigBlock", "ConfigEdit", "ConfigWriter", "PaletteWriter", "FrameBuilder", "LibUSBTransport", "openTransport"] {
            let users = Set(try sources().filter { try !matches(#"\b("# + type + #")\b"#, in: code($0.value)).isEmpty }.keys)
            XCTAssertFalse(users.isEmpty, "control: \(type)")
            XCTAssertEqual(users.filter { $0.hasPrefix("Hi75App") }, [], type)
        }
    }

    // MARK: - Writing over the 2.4G receiver

    /// Every command byte that can be framed for a wireless device, over all 256: two reads, one write.
    func testTheWirelessCommandSet() throws {
        XCTAssertEqual(WirelessWrite.allCases.map(\.rawValue), [0x04])
        let world = FakeReceiver()
        let frames = WirelessRead.allCases.map(WirelessFrame.request) + (try packets(of: world)).map(\.frame)
        XCTAssertEqual(frames.count, 2 + 10, "control")
        let produced = Set(frames.map { $0[1] })
        for byte in UInt8.min...UInt8.max {
            XCTAssertEqual(produced.contains(byte), [0x4A, 0x44, 0x04].contains(byte), Hex.byte(byte))
            XCTAssertEqual(WirelessRead(rawValue: byte) != nil || WirelessWrite(rawValue: byte) != nil, produced.contains(byte), Hex.byte(byte))
        }
        // Sub nibble 0, and a length byte that says how many bytes there are.
        for frame in frames.dropFirst(2) { XCTAssertEqual(frame[4], frame[3] == 9 ? 2 : 14) }
        // A frame is put together in two places: a function that takes a read, and one whose bytes nothing
        // but the initializers of the two packets makes use of, which nobody else can call.
        XCTAssertEqual(try lines(containing: "frame(index:"), [
            "Hi75AppSupport/BluetoothConfig.swift: frame = ReceiverPacket.frame(index: index, payload: payload)",
            "Hi75AppSupport/ReceiverConfig.swift: frame = Self.frame(index: index, payload: payload)",
            "Hi75AppSupport/ReceiverConfig.swift: static func frame(index: Int, payload: ArraySlice<UInt8>) -> [UInt8] {",
        ])
        XCTAssertEqual(try lines(containing: "WirelessFrame.checksum(") + lines(containing: "[checksum("), [
            "Hi75AppSupport/ReceiverConfig.swift: return body + [WirelessFrame.checksum(body)]",
            "Hi75AppSupport/WirelessRead.swift: frame[WirelessFrame.checksumIndex] == WirelessFrame.checksum(frame.dropLast())",
            "Hi75AppSupport/WirelessRead.swift: return body + [checksum(body)]",
        ])
        XCTAssertEqual(try lines(containing: "WirelessWrite"), [
            "Hi75AppSupport/ReceiverConfig.swift: enum WirelessWrite: UInt8, CaseIterable {",
            "Hi75AppSupport/ReceiverConfig.swift: WirelessFrame.reportNumber, WirelessWrite.config.rawValue, UInt8(ReceiverTarget.packetCount), UInt8(index), UInt8(payload.count),",
            "Hi75AppSupport/ReceiverConfig.swift: guard let packet = WirelessPacket(frame), packet.command & 0x7F == WirelessWrite.config.rawValue else { return nil }",
            "Hi75AppSupport/ReceiverConfig.swift: if packet.command != WirelessWrite.config.rawValue || packet.hasError { return .refusal(OtherReply(frame)) }",
        ])
    }

    /// The ten packets of the block the keyboard of `world` holds, by the way they are made in the app.
    private func packets(of world: FakeReceiver) throws -> [ReceiverPacket] {
        let rest = WirelessRest(now: { world.time }, isQuiet: { true }, isAnyKeyDown: { false })
        let blocks: [ReceiverBlock] = try world.withReceiver { channel in
            (0..<2).compactMap { _ in
                while channel.nextReport(within: 0.5) != nil {}
                return ReceiverRead.take(from: channel, over: ReceiverConnection(id: nil), rest: rest, next: channel.nextReport, log: { _ in }).block
            }
        }.get()
        let target = ReceiverTarget(try XCTUnwrap(ReceiverBaseline(blocks[0], blocks[1])))
        return (0..<ReceiverTarget.packetCount).map(target.packet)
    }

    /// Nothing but the receiver proves to be the receiver, and the proof is made in one place, from the
    /// ids of the very device that is about to be opened.
    func testOnlyTheReceiverCanBeWrittenTo() throws {
        for vendor in [nil, 0x258A, 0x3554, 0x3553, 0] {
            for product in 0...0xFFFF {
                XCTAssertEqual(ReceiverCapability(vendorID: vendor, productID: product) != nil, vendor == 0x3554 && product == 0xFA09, "\(product)")
            }
            XCTAssertNil(ReceiverCapability(vendorID: vendor, productID: nil))
        }
        XCTAssertNil(ReceiverCapability(vendorID: Int(WirelessTarget.vendorID), productID: Int(WirelessTarget.bluetoothProductID)), "Bluetooth")
        XCTAssertEqual(try lines(containing: "ReceiverCapability"), [
            "Hi75App/WirelessHID.swift: let receiver: ReceiverCapability?",
            "Hi75App/WirelessHID.swift: receiver = ReceiverCapability(vendorID: vendorID, productID: productID)",
            "Hi75App/WirelessHID.swift: let capability: ReceiverCapability",
            "Hi75App/WirelessHID.swift: init(device: WirelessHID.Device, inbox: Inbox, capability: ReceiverCapability) {",
            "Hi75AppSupport/WirelessDevice.swift: public struct ReceiverCapability: Sendable {",
            "Hi75AppSupport/WirelessReading.swift: var capability: ReceiverCapability { get }",
        ])
        XCTAssertEqual(try lines(containing: "(vendorID, productID) = "), [
            "Hi75App/WirelessHID.swift: let (vendorID, productID) = (number(kIOHIDVendorIDKey), number(kIOHIDProductIDKey))",
        ])
        // A writable channel is made from the proof, which a Bluetooth device does not have.
        XCTAssertEqual(try lines(containing: "ReceiverChannel"), [
            "Hi75App/WirelessHID.swift: func withReceiver<T>(_ body: (ReceiverChannel) -> T) -> Result<T, WirelessOpenFailure> {",
            "Hi75App/WirelessHID.swift: private final class Receiver: Channel, ReceiverChannel {",
            "Hi75AppSupport/ReceiverConnection.swift: static func of(_ channel: ReceiverChannel, known: ReceiverConnection?) -> ReceiverConnection {",
            "Hi75AppSupport/ReceiverWriter.swift: private let channel: ReceiverChannel",
            "Hi75AppSupport/ReceiverWriter.swift: channel: ReceiverChannel, connection: ReceiverConnection, rest: WirelessRest, notBefore: TimeInterval, editing: ReceiverEditing,",
            "Hi75AppSupport/WirelessMonitor.swift: func withReceiver<T>(_ body: (ReceiverChannel) -> T) -> Result<T, WirelessOpenFailure>",
            "Hi75AppSupport/WirelessMonitor.swift: private func connection(of channel: ReceiverChannel) -> ReceiverConnection {",
            "Hi75AppSupport/WirelessReading.swift: public protocol ReceiverChannel: WirelessChannel {",
        ])
        XCTAssertEqual(try lines(containing: "Receiver(device:"), [
            "Hi75App/WirelessHID.swift: device.receiver.map { body(Receiver(device: device, inbox: inbox, capability: $0)) }",
        ])
        XCTAssertEqual(try lines(containing: "withDevice(WirelessTarget"), [
            "Hi75App/WirelessHID.swift: withDevice(WirelessTarget.bluetoothProductID) { body(Channel(device: $0, inbox: $1)) }",
            "Hi75App/WirelessHID.swift: withDevice(WirelessTarget.receiverProductID) { device, inbox in",
            "Hi75App/WirelessHID.swift: withDevice(WirelessTarget.bluetoothProductID) { device, inbox in", // see `testOnlyTheKeyboardProvesToBeOnBluetooth`
        ])
    }

    /// One writer, made in one place, for one job at a time; and nobody else sends a packet.
    func testOneWriterForTheReceiver() throws {
        XCTAssertEqual(try lines(containing: "ReceiverWriter("), ["Hi75AppSupport/WirelessMonitor.swift: let writer = ReceiverWriter("])
        XCTAssertEqual(try lines(containing: "withReceiver"), [
            "Hi75App/WirelessHID.swift: func withReceiver<T>(_ body: (ReceiverChannel) -> T) -> Result<T, WirelessOpenFailure> {",
            "Hi75AppSupport/WirelessMonitor.swift: func withReceiver<T>(_ body: (ReceiverChannel) -> T) -> Result<T, WirelessOpenFailure>",
            "Hi75AppSupport/WirelessMonitor.swift: ? link.withReceiver { WirelessReading.take(from: $0, over: connection(of: $0), rest: rest, isBatteryOnly: isBatteryOnly, log: note) }",
            "Hi75AppSupport/WirelessMonitor.swift: let result = link.withReceiver { channel in",
        ])
        XCTAssertEqual(try lines(containing: "channel.send(").filter { $0.contains("Receiver") }, [
            "Hi75AppSupport/ReceiverRead.swift: log(.requested(.config, status: channel.send(.config)))",
            "Hi75AppSupport/ReceiverWriter.swift: log(.packetSent(packet, send: report.sends, status: channel.send(packet)))",
        ])
        XCTAssertEqual(try lines(containing: "deliver(").filter { $0.contains("Receiver") }, [
            "Hi75AppSupport/ReceiverWriter.swift: let report = deliver(target.packet(index), sends: 1)", // the lab, which is closed
            "Hi75AppSupport/ReceiverWriter.swift: let report = deliver(target.packet(index), sends: Timing.sends)", // the whole block
            "Hi75AppSupport/ReceiverWriter.swift: private func deliver(_ packet: ReceiverPacket, sends: Int) -> PacketReport {",
        ])
        // And how often: the last packet once, whoever calls.
        XCTAssertEqual(try lines(containing: "let most = ").filter { $0.contains("ReceiverWriter") }, [
            "Hi75AppSupport/ReceiverWriter.swift: let most = packet.index == ReceiverTarget.packetCount - 1 ? 1 : sends",
        ])
        XCTAssertEqual(try lines(containing: "report.sends"), [
            "Hi75AppSupport/ReceiverWriter.swift: guard report.sends > 0 else { break }",
            "Hi75AppSupport/ReceiverWriter.swift: while report.sends < most, !report.echoed {",
            "Hi75AppSupport/ReceiverWriter.swift: report.sends += 1",
            "Hi75AppSupport/ReceiverWriter.swift: log(.packetSent(packet, send: report.sends, status: channel.send(packet)))",
        ])
        // Who sets a write off, from the page down.
        XCTAssertEqual(try lines(containing: ".perform(").filter { $0.hasPrefix("Hi75App") }, [
            "Hi75AppSupport/BridgeService.swift: wireless.perform(job) { error in",
            "Hi75AppSupport/WirelessMonitor.swift: return desk.perform(job, with: writer)",
            "Hi75AppSupport/WirelessMonitor.swift: desk.bluetooth.perform(", // see `testOneWriterForBluetooth`
        ])
        let monitor = code(try XCTUnwrap(sources()["Hi75AppSupport/WirelessMonitor.swift"]))
        XCTAssertTrue(monitor.contains("if let refusal = desk.refusal(of: job, on: updatePresence()) { return refusal }"), "asked before the receiver is opened")
    }

    /// Round 2 of the lab, line by line.
    func testTheTableOfTheLab() throws {
        XCTAssertEqual(LabExperiment.allCases, [.y1, .y2, .y3])
        XCTAssertEqual(Set(LabExperiment.table.keys), Set(LabExperiment.allCases))
        for (experiment, lone, kept, after, needsRestart, kind) in [
            (.y1, nil, .kept, nil, false, .y1), (.y2, 5, .fromStored, .y1, false, .y2), (.y3, nil, .kept, .y2, true, .y3),
        ] as [(LabExperiment, Int?, ReceiverVerdict, LabExperiment?, Bool, ReceiverWriteKind)] {
            let plan = experiment.plan
            XCTAssertEqual(plan.write, [0, 1, 2, 3, 4, 4, 6, 7, 8, 9], "every packet but 5, and nothing out of order")
            XCTAssertEqual(plan.lone, lone)
            XCTAssertEqual(plan.kept, kept)
            XCTAssertEqual(plan.opensAfter?.experiment, after)
            XCTAssertEqual(plan.opensAfter?.verdict, after?.plan.kept)
            XCTAssertEqual(plan.needsRestart, needsRestart)
            XCTAssertEqual(plan.kind, kind)
        }
        XCTAssertEqual(ReceiverTarget.range(ofPacket: LabExperiment.missingPacket), 70..<84)
    }

    /// Round 2 is closed: no packet of an experiment can go out. The writer wants a permit, there is one
    /// only if the constant says so, and nothing but the tests sets another. That the refusal comes
    /// before anything is sent or read: `LabTests.testRoundTwoIsClosedInThisBuild`.
    func testRoundTwoOfTheLabIsClosed() throws {
        XCTAssertFalse(LabRound2.isOpen)
        XCTAssertNil(LabPermit(isOpen: LabRound2.isOpen))
        XCTAssertEqual(try lines(containing: "LabRound2"), [
            "Hi75AppSupport/ReceiverDesk.swift: var permit = LabPermit(isOpen: LabRound2.isOpen)", "Hi75AppSupport/ReceiverLab.swift: enum LabRound2 {",
        ])
        XCTAssertEqual(try lines(containing: "static let isOpen"), ["Hi75AppSupport/ReceiverLab.swift: static let isOpen = false"])
        XCTAssertEqual(try lines(containing: "LabPermit"), [
            "Hi75AppSupport/ReceiverDesk.swift: var permit = LabPermit(isOpen: LabRound2.isOpen)", "Hi75AppSupport/ReceiverLab.swift: struct LabPermit {",
            "Hi75AppSupport/ReceiverWriter.swift: _ experiment: LabExperiment, by permit: LabPermit, restart: LabRun.Restart?, willSend: (ReceiverTarget) throws -> Void, willLock: () -> Void",
        ])
        XCTAssertEqual(try lines(containing: "init?(isOpen"), ["Hi75AppSupport/ReceiverLab.swift: init?(isOpen: Bool) { guard isOpen else { return nil } }"])
        XCTAssertEqual(try lines(containing: "permit").filter { $0.hasPrefix("Hi75AppSupport/ReceiverDesk") }, [
            "Hi75AppSupport/ReceiverDesk.swift: var permit = LabPermit(isOpen: LabRound2.isOpen)",
            "Hi75AppSupport/ReceiverDesk.swift: if case .experiment = job, permit == nil { return .labClosed }",
            "Hi75AppSupport/ReceiverDesk.swift: guard let permit else { throw ReceiverRefusal.labClosed }",
            "Hi75AppSupport/ReceiverDesk.swift: experiment, by: permit, restart: restart, willSend: willSend, willLock: { [self] in try? remember { $0.isLocked = true } })",
            "Hi75AppSupport/ReceiverDesk.swift: isEnabled: permit != nil && isOn && isOnReceiver && !isBusy && !memory.isLocked && block != nil && memory.isOpen($0),",
        ])
        XCTAssertEqual(try lines(containing: "writer.run("), [
            "Hi75AppSupport/BluetoothDesk.swift: let run = try ReceiverEditing.uninterrupted { try writer.run(experiment, target, willSend: willSend) }",
            "Hi75AppSupport/ReceiverDesk.swift: try writer.run(",
        ])
    }

    /// The first of the two reads of a baseline may be remembered, by what the monitor holds for the
    /// receiver that is plugged in, and by nothing else. What ends the memory: `ReceiverTests`.
    func testWhatIsRememberedOfAConnection() throws {
        XCTAssertEqual(try lines(containing: "ReceiverConnection("), ["Hi75AppSupport/ReceiverConnection.swift: return ReceiverConnection(id: channel.connectionID)"])
        XCTAssertEqual(try lines(containing: "ReceiverConnection.of("), [
            "Hi75AppSupport/WirelessMonitor.swift: let current = ReceiverConnection.of(channel, known: connection)",
        ])
        XCTAssertEqual(try lines(containing: "hasRead(").filter { $0.contains("/Receiver") }, [
            "Hi75AppSupport/ReceiverConnection.swift: func hasRead(_ block: ReceiverBlock?) { newest = block }",
            "Hi75AppSupport/ReceiverRead.swift: defer { connection.hasRead(read.block) }",
        ])
        XCTAssertEqual(try lines(containing: "connection.newest"), [
            "Hi75AppSupport/ReceiverWriter.swift: for _ in 0..<(connection.newest == nil ? 1 : 2) {",
            "Hi75AppSupport/ReceiverWriter.swift: let first = try connection.newest ?? whole(read())",
        ])
        XCTAssertEqual(try lines(containing: "entryID"), [
            "Hi75App/WirelessHID.swift: let entryID: UInt64?",
            "Hi75App/WirelessHID.swift: entryID = IORegistryEntryGetRegistryEntryID(service.entry, &id) == KERN_SUCCESS ? id : nil",
            "Hi75App/WirelessHID.swift: var connectionID: UInt64? { device.entryID }",
        ])
    }

    /// The census reads over Bluetooth with the request the reader sends anyway. It has no channel that
    /// takes a packet, and what it gathers is never a block.
    func testTheCensusOnlyReads() throws {
        let census = code(try XCTUnwrap(sources()["Hi75AppSupport/BluetoothCensus.swift"]))
        for name in ["ReceiverChannel", "ReceiverPacket", "ReceiverTarget(", "ReceiverBaseline", "ReceiverAssembly", "ReceiverWriter", "WirelessFrame", ".send(", "withReceiver", "ReceiverBlock("] {
            XCTAssertFalse(census.contains(name), name)
            XCTAssertFalse(try lines(containing: name).isEmpty, "control: \(name)")
        }
        XCTAssertEqual(try lines(containing: "takeBluetoothConfig("), [
            "Hi75AppSupport/BluetoothCensus.swift: guard let read = WirelessReading.takeBluetoothConfig(from: channel, rest: rest, next: next, log: log) else { continue }",
            "Hi75AppSupport/BluetoothWriter.swift: let read = WirelessReading.takeBluetoothConfig(from: channel, rest: rest, next: next, log: log)",
            "Hi75AppSupport/WirelessReading.swift: guard let read = takeBluetoothConfig(from: channel, rest: rest, next: next, log: log) else { return reading }",
            "Hi75AppSupport/WirelessReading.swift: static func takeBluetoothConfig(",
        ])
        XCTAssertEqual(try lines(containing: "BluetoothCensus.take("), ["Hi75AppSupport/WirelessMonitor.swift: BluetoothCensus.take("])
        XCTAssertEqual(try lines(containing: "link.withChannel"), [
            "Hi75AppSupport/WirelessMonitor.swift: : link.withChannel { WirelessReading.take(from: $0, over: nil, rest: rest, isBatteryOnly: isBatteryOnly, log: note) }",
            "Hi75AppSupport/WirelessMonitor.swift: let result = link.withChannel { channel in",
        ])
        // The page starts it, and nothing else does.
        XCTAssertEqual(try lines(containing: "startCensus()"), [
            "Hi75AppSupport/BridgeService.swift: if method == .labCensusStart { try wireless.startCensus() } else { wireless.stopCensus() }",
            "Hi75AppSupport/WirelessMonitor.swift: func startCensus() throws {",
        ])
        // The receiver's block that is kept to compare with goes there and nowhere else.
        XCTAssertEqual(try lines(containing: "KnownBlock").filter { !$0.hasPrefix("Hi75AppSupport/BluetoothCensus.swift") }, [])
        XCTAssertEqual(try lines(containing: "knownBlock()"), [
            "Hi75AppSupport/BluetoothCensus.swift: func knownBlock() -> KnownBlock? {",
            "Hi75AppSupport/WirelessMonitor.swift: let report = CensusReport(taken.reads, end: taken.end, at: date(), receiver: desk.census.knownBlock())",
        ])
        XCTAssertEqual(try lines(containing: "CensusStore("), ["Hi75AppSupport/ReceiverDesk.swift: census = CensusStore(directory: directory)"])
        XCTAssertEqual(try lines(containing: "receiver-block") + lines(containing: "bluetooth-census"), [
            "Hi75AppSupport/BluetoothCensus.swift: static let blockFile = \"receiver-block.json\"",
            "Hi75AppSupport/BluetoothCensus.swift: static let reportFile = \"bluetooth-census.json\"",
        ])
        XCTAssertEqual(try lines(containing: "bytes(ofHex"), [
            "Hi75AppSupport/BluetoothCensus.swift: let bytes = ReceiverBlock.bytes(ofHex: file.block), bytes.count == ReceiverBlock.size, bytes.suffix(2) == ReceiverBlock.trailer",
            "Hi75AppSupport/BluetoothKnown.swift: let text = file.block, let bytes = ReceiverBlock.bytes(ofHex: text), bytes.count == ReceiverBlock.size,",
            // Compared with a whole read, and nothing else.
            "Hi75AppSupport/BluetoothLab.swift: guard let target = ReceiverBlock.bytes(ofHex: block), target.count == ReceiverBlock.size else { return nil }",
            "Hi75AppSupport/BluetoothLab.swift: let target = ReceiverBlock.bytes(ofHex: unclear.target).flatMap { $0.count == bytes.count ? $0 : nil }",
            // Compared with what was sent.
            "Hi75AppSupport/BluetoothLighting.swift: ReceiverBlock.bytes(ofHex: packet.payload).map { BluetoothKnown.isSame($0, as: intended, inPacket: packet.index) } ?? false",
            "Hi75AppSupport/BluetoothLighting.swift: guard let payload = ReceiverBlock.bytes(ofHex: packet.payload), payload.count == range.count else { return false }",
            "Hi75AppSupport/ReceiverConfig.swift: static func bytes(ofHex text: String) -> [UInt8]? {",
            "Hi75AppSupport/ReceiverDesk.swift: guard let last = memory.lastIntended, let bytes = ReceiverBlock.bytes(ofHex: last.block), bytes.count == block.bytes.count else { return nil }",
        ])
    }

    /// From frames to frames: each step can only be made from the one before it, in one file.
    func testABlockForTheReceiverComesFromTheReceiver() throws {
        let text = code(try XCTUnwrap(sources()["Hi75AppSupport/ReceiverConfig.swift"]))
        XCTAssertEqual(try matches(#"^ {4}((?:\w+ )*init\b.*) \{$"#, in: text), [
            "fileprivate init?(_ bytes: [UInt8], startedAt: TimeInterval, endedAt: TimeInterval)", // ReceiverBlock
            "init(startedAt: TimeInterval)", // ReceiverAssembly, filled frame by frame
            "init?(_ first: ReceiverBlock, _ second: ReceiverBlock)", // ReceiverBaseline
            "init(_ baseline: ReceiverBaseline, edit: ([UInt8]) throws -> [UInt8]) throws", // ReceiverTarget
            "fileprivate init(index: Int, payload: ArraySlice<UInt8>)", // ReceiverPacket
        ])
        XCTAssertEqual(try matches(#"^ {4}((?:\w+ )*init\b.*\})$"#, in: text), ["init(_ baseline: ReceiverBaseline) { bytes = baseline.block.bytes }"]) // ReceiverTarget
        for (call, expected) in [
            ("ReceiverBlock(", ["ReceiverConfig.swift: return ReceiverBlock(bytes.flatMap { $0 }, startedAt: startedAt, endedAt: endedAt)"]),
            ("ReceiverBaseline(", ["ReceiverWriter.swift: if let baseline = ReceiverBaseline(first, second) { return baseline }"]),
            ("ReceiverTarget(", [
                "ReceiverLab.swift: write: try confined(ReceiverTarget(baseline, edit: editing.otherEffect), to: 0),",
                "ReceiverLab.swift: return try confined(ReceiverTarget(baseline) { try editing.otherBrightness(on: $0, within: range) }, to: index)",
                "ReceiverWriter.swift: let target = try ReceiverTarget(baseline) { try editing.lighting(change, on: $0) }",
                "ReceiverWriter.swift: let (attempts, last) = writeUntilRight(ReceiverTarget(baseline))",
            ]),
            ("ReceiverPacket(", ["ReceiverConfig.swift: func packet(_ index: Int) -> ReceiverPacket { ReceiverPacket(index: index, payload: bytes[Self.range(ofPacket: index)]) }"]),
        ] { XCTAssertEqual(try lines(containing: call), expected.map { "Hi75AppSupport/" + $0 }, call) }
        // No other way in: neither decoded, nor added by an extension.
        for type in ["ReceiverBlock", "ReceiverAssembly", "ReceiverBaseline", "ReceiverTarget", "ReceiverPacket"] {
            let declared = try sources().values.flatMap { try matches(#"\b((?:struct|extension|class)\s+"# + type + #"\b[^{]*)\{"#, in: code($0)) }
            XCTAssertEqual(declared.count, 1, type)
            XCTAssertFalse(declared[0].contains("Codable") || declared[0].contains("Decodable"), type)
        }
        // What Hi75Core lends: an edit of the bytes it is given. Nothing here gives out the block of a backup.
        let editing = code(try XCTUnwrap(sources()["Hi75Core/ReceiverEditing.swift"]))
        XCTAssertEqual(try matches(#"^ {4}public (?:static )?(func .*|init.*) \{"#, in: editing).map { $0.components(separatedBy: " { ")[0] }, [
            "init(supportDirectory: URL)", "func uninterrupted<T>(_ work: () throws -> T) throws -> T", "func canBeUndoneOverTheCable() -> Bool",
            "func seemsUndoableOverTheCable() -> Bool",
            "func differencesFromNewestBackup(_ block: [UInt8]) -> (id: String, changes: [ByteChange])?",
            "func lighting(_ change: Lighting, on block: [UInt8]) throws -> [UInt8]", "func otherEffect(on block: [UInt8]) throws -> [UInt8]",
            "func otherBrightness(on block: [UInt8], within range: Range<Int>) throws -> [UInt8]",
        ])
        XCTAssertEqual(try matches(#"\b(Backup\.\w+|OriginalBackup\.\w+)"#, in: editing).sorted(), [
            "Backup.isWayBack", "Backup.list", "Backup.root",
        ], "looks, and never loads one to write it")
        XCTAssertEqual(try lines(containing: "ReceiverEditing").filter { !$0.hasPrefix("Hi75AppSupport/Receiver") && !$0.hasPrefix("Hi75AppSupport/Bluetooth") }, [
            "Hi75AppSupport/BridgeService.swift: private static func lighting(_ request: BridgeRequest) throws -> ReceiverEditing.Lighting {",
            "Hi75AppSupport/BridgeService.swift: guard request.keys.isSubset(of: ReceiverEditing.Lighting.keys), !request.keys.isEmpty,",
            "Hi75AppSupport/BridgeService.swift: let change = try? JSONDecoder().decode(ReceiverEditing.Lighting.self, from: request.paramsJSON)",
            "Hi75AppSupport/BridgeService.swift: let change: ReceiverEditing.Lighting",
            "Hi75AppSupport/WirelessMonitor.swift: func lightOverBluetooth(_ change: ReceiverEditing.Lighting, completion: @escaping @Sendable (Error?) -> Void) {",
            "Hi75AppSupport/WirelessMonitor.swift: private func write(_ change: ReceiverEditing.Lighting, _ desk: ReceiverDesk) -> Error? {",
            "Hi75Core/ReceiverEditing.swift: public struct ReceiverEditing: Sendable {",
        ], "the writers for the cable do not use it")
    }

    // MARK: - Writing over Bluetooth

    /// Nothing but the keyboard itself proves to be on Bluetooth, and only there is the proof made and used.
    func testOnlyTheKeyboardProvesToBeOnBluetooth() throws {
        for vendor in [nil, 0x258A, 0x3554, 0x3553, 0] {
            for product in 0...0xFFFF {
                XCTAssertEqual(BluetoothCapability(vendorID: vendor, productID: product) != nil, vendor == 0x3554 && product == 0xFA07, "\(product)")
            }
            XCTAssertNil(BluetoothCapability(vendorID: vendor, productID: nil))
        }
        XCTAssertEqual(try lines(containing: "BluetoothCapability"), [
            "Hi75App/WirelessHID.swift: let bluetooth: BluetoothCapability?",
            "Hi75App/WirelessHID.swift: bluetooth = BluetoothCapability(vendorID: vendorID, productID: productID)",
            "Hi75App/WirelessHID.swift: let capability: BluetoothCapability",
            "Hi75App/WirelessHID.swift: init(device: WirelessHID.Device, inbox: Inbox, capability: BluetoothCapability) {",
            "Hi75AppSupport/WirelessDevice.swift: public struct BluetoothCapability: Sendable {",
            "Hi75AppSupport/WirelessReading.swift: var capability: BluetoothCapability { get }",
        ])
        XCTAssertEqual(try lines(containing: "Bluetooth(device:"), [
            "Hi75App/WirelessHID.swift: device.bluetooth.map { body(Bluetooth(device: device, inbox: inbox, capability: $0)) }",
        ])
        // The channel that can write goes to the writer, by way of the desk, and to nobody else.
        XCTAssertEqual(try lines(containing: "BluetoothWriteChannel"), [
            "Hi75App/WirelessHID.swift: func withBluetoothWriter<T>(_ body: (BluetoothWriteChannel) -> T) -> Result<T, WirelessOpenFailure> {",
            "Hi75App/WirelessHID.swift: private final class Bluetooth: Channel, BluetoothWriteChannel {",
            "Hi75AppSupport/BluetoothDesk.swift: _ experiment: BluetoothExperiment, _ target: BluetoothTarget, over channel: BluetoothWriteChannel, rest: WirelessRest,",
            "Hi75AppSupport/BluetoothDesk.swift: _ target: BluetoothTarget, over channel: BluetoothWriteChannel, rest: WirelessRest, lastKeyAt: @escaping () -> TimeInterval,",
            "Hi75AppSupport/BluetoothWriter.swift: private let channel: BluetoothWriteChannel",
            "Hi75AppSupport/BluetoothWriter.swift: channel: BluetoothWriteChannel, rest: WirelessRest, lastKeyAt: @escaping () -> TimeInterval, notBefore: TimeInterval,",
            "Hi75AppSupport/WirelessMonitor.swift: func withBluetoothWriter<T>(_ body: (BluetoothWriteChannel) -> T) -> Result<T, WirelessOpenFailure>",
            "Hi75AppSupport/WirelessMonitor.swift: private func write(_ desk: ReceiverDesk, _ work: (BluetoothWriteChannel, _ notBefore: TimeInterval) -> Error?) -> Error? {",
            "Hi75AppSupport/WirelessReading.swift: public protocol BluetoothWriteChannel: WirelessChannel {",
        ])
    }

    /// One writer that sends in one place; and two ways to it from the page down, of which neither knows the other.
    func testOneWriterForBluetooth() throws {
        XCTAssertEqual(try lines(containing: "BluetoothWriter("), Array(repeating: "Hi75AppSupport/BluetoothDesk.swift: let writer = BluetoothWriter(", count: 2))
        XCTAssertEqual(try lines(containing: "writer.run(") .filter { $0.contains("/Bluetooth") } + lines(containing: "writer.change("), [
            "Hi75AppSupport/BluetoothDesk.swift: let run = try ReceiverEditing.uninterrupted { try writer.run(experiment, target, willSend: willSend) }",
            "Hi75AppSupport/BluetoothDesk.swift: let (run, read) = try ReceiverEditing.uninterrupted { try writer.change(target, served: served, isFirst: isFirst, willSend: willSend) }",
        ])
        XCTAssertEqual(try lines(containing: "try write(").filter { $0.contains("/BluetoothWriter") }.count, 2, "one for the experiments, one for the lighting")
        XCTAssertEqual(try lines(containing: "lightOverBluetooth("), [
            "Hi75AppSupport/BridgeService.swift: if method == .bluetoothLighting { return lightOverBluetooth(request, completion: completion) }",
            "Hi75AppSupport/BridgeService.swift: private func lightOverBluetooth(_ request: BridgeRequest, completion: @escaping @Sendable (Reply) -> Void) {",
            "Hi75AppSupport/BridgeService.swift: wireless.lightOverBluetooth(change) { error in",
            "Hi75AppSupport/WirelessMonitor.swift: func lightOverBluetooth(_ change: ReceiverEditing.Lighting, completion: @escaping @Sendable (Error?) -> Void) {",
        ])
        XCTAssertEqual(try lines(containing: ".bluetooth.change("), ["Hi75AppSupport/WirelessMonitor.swift: desk.bluetooth.change(target, over: channel, rest: rest, lastKeyAt: lastKeyAt, notBefore: notBefore, date: date, log: note)"])
        XCTAssertEqual(try lines(containing: "link.withBluetoothWriter"), ["Hi75AppSupport/WirelessMonitor.swift: let result = link.withBluetoothWriter { channel in"])
        XCTAssertEqual(try lines(containing: "runOverBluetooth("), [
            "Hi75AppSupport/BridgeService.swift: if method == .labBluetoothRun { return runOverBluetooth(request, completion: completion) }",
            "Hi75AppSupport/BridgeService.swift: private func runOverBluetooth(_ request: BridgeRequest, completion: @escaping @Sendable (Reply) -> Void) {",
            "Hi75AppSupport/BridgeService.swift: wireless.runOverBluetooth(choice.experiment, shown: choice.block) { error in",
            "Hi75AppSupport/WirelessMonitor.swift: func runOverBluetooth(_ experiment: BluetoothExperiment, shown: String, completion: @escaping @Sendable (Error?) -> Void) {",
        ])
        let writer = code(try XCTUnwrap(sources()["Hi75AppSupport/BluetoothWriter.swift"]))
        XCTAssertEqual(try matches(#"(channel\.send\(|deliver\()"#, in: writer), ["deliver(", "deliver(", "channel.send("], "the call, the function and what it sends with")
        // What the page sent is compared, with what will be sent, and nothing else.
        XCTAssertEqual(try lines(containing: "shown").filter { $0.contains("BluetoothDesk") && !$0.contains("case .notAsShown") }, [
            "Hi75AppSupport/BluetoothDesk.swift: func target(for experiment: BluetoothExperiment, shown: String, _ situation: BluetoothSituation) throws -> BluetoothTarget {",
            "Hi75AppSupport/BluetoothDesk.swift: guard ReceiverBlock.hex(target.bytes) == shown else { throw BluetoothRefusal.notAsShown }",
        ])
    }

    /// The two experiments, line by line.
    func testTheTableOfTheBluetoothExperiments() throws {
        XCTAssertEqual(BluetoothExperiment.allCases.map(\.rawValue), ["B1", "B2"])
        XCTAssertEqual(Set(BluetoothExperiment.table.keys), Set(BluetoothExperiment.allCases))
        for (experiment, changesEffect, good, after) in [
            (.b1, false, .nothingWrongSeen, nil), (.b2, true, .applied, .b1),
        ] as [(BluetoothExperiment, Bool, BluetoothVerdict, BluetoothExperiment?)] {
            XCTAssertEqual(BluetoothOrder(experiment).terms.packets, Array(0..<10))
            XCTAssertEqual(experiment.plan.changesEffect, changesEffect)
            XCTAssertEqual(experiment.plan.good, good)
            XCTAssertEqual(experiment.plan.opensAfter, after)
        }
        XCTAssertEqual(BluetoothBlock.mayBeCarried, [3, 7])
        XCTAssertEqual(BluetoothReadyTarget.mustArrive, [0, 1])
        XCTAssertEqual(BluetoothTarget.effectOffset, 10)
        XCTAssertEqual(ReceiverEditing.ordinaryEffects, [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 15, 16, 17], "9 and 14 are none, and 18 changes byte 9 as well")
        XCTAssertEqual(try lines(containing: "ordinaryEffects"), [
            "Hi75AppSupport/BluetoothConfig.swift: ReceiverEditing.ordinaryEffects.contains(Int(after[Self.effectOffset]))",
            "Hi75AppSupport/BluetoothConfig.swift: [known.bytes, after].allSatisfy({ ReceiverEditing.ordinaryEffects.contains(Int($0[Self.effectOffset])) })",
            "Hi75Core/ReceiverEditing.swift: public static let ordinaryEffects = FirmwareEffects.fnCycle.filter { $0 != FirmwareEffects.customFlagEffect }",
        ])
        XCTAssertEqual(BluetoothVerdict.allCases.filter(\.locks), [.unknown, .unexpected])
        XCTAssertEqual([BluetoothGathering.window, BluetoothCarrier.maxAge], [15 * 60, 60 * 60])
    }

    /// Everything that may hand a block to the writer, line by line. A new order goes red here.
    func testTheTableOfTheOrdersOverBluetooth() throws {
        XCTAssertEqual(BluetoothOrder.allCases.map(\.rawValue), ["B1", "B2", "lighting"])
        XCTAssertEqual(Set(BluetoothOrder.table.keys), Set(BluetoothOrder.allCases))
        XCTAssertEqual(BluetoothExperiment.allCases.map { BluetoothOrder($0) }, [.b1, .b2])
        for (order, origins, mayChange, isLinkFlagCompared) in [
            (.b1, [.bluetooth, .carried], [], true), (.b2, [.bluetooth, .carried], [10], true), (.lighting, [.known], Set([9, 10] + Array(58...93)), false),
        ] as [(BluetoothOrder, Set<BluetoothBlock.Origin>, Set<Int>, Bool)] {
            XCTAssertEqual(order.terms, .init(packets: Array(0..<10), origins: origins, mayChange: mayChange, isLinkFlagCompared: isLinkFlagCompared))
        }
        XCTAssertEqual(try lines(containing: "Terms(").filter { !$0.contains("Hi75AppSupport/BluetoothLighting.swift: .") }, [])
        XCTAssertEqual(BluetoothLightingOutcome.allCases.filter(\.isDone), [.applied, .sent])
        XCTAssertEqual([BluetoothWriter.Timing.freshFirst, BluetoothWriter.Timing.freshLater, BluetoothWriter.Timing.freshMost], [3, 1, 3])
        XCTAssertEqual([BluetoothWriter.Timing.readsOfCommon, BluetoothWriter.Timing.readsOfOthers], [3, 6])
        XCTAssertEqual(BluetoothWriter.Timing.common, [0, 1, 5])
        XCTAssertEqual(BluetoothWriter.Timing.freshFor, 10)
    }

    /// Two sources and a file, all in one place. A third goes red here, and so does one that knows the cable.
    func testAKnownBlockHasTwoSources() throws {
        let text = code(try XCTUnwrap(sources()["Hi75AppSupport/BluetoothKnown.swift"]))
        XCTAssertEqual(try matches(#"^ {4}((?:\w+ )*init\b.*) \{"#, in: text), [
            "init(_ block: ReceiverBlock, at date: Date)", "fileprivate init(bytes: [UInt8], source: Source, at date: Date, keyboard: String?)",
            "init(directory: URL)", // BluetoothKnownStore
        ])
        XCTAssertEqual(try matches(#"^ {4}((?:\w+ )*func\b.*-> BluetoothKnown\??) \{"#, in: text), [
            "func replaced(by target: BluetoothTarget, at date: Date, on keyboard: String?) -> BluetoothKnown", "func written(on keyboard: String?) -> BluetoothKnown",
            "func outdated() -> BluetoothKnown", "func load() -> BluetoothKnown?",
        ])
        XCTAssertEqual(try lines(containing: "BluetoothKnown("), [
            "Hi75AppSupport/BluetoothDesk.swift: keep(BluetoothKnown(block, at: date))",
            "Hi75AppSupport/BluetoothKnown.swift: var known = BluetoothKnown(bytes: target.bytes, source: .bluetooth, at: date, keyboard: keyboard)",
            "Hi75AppSupport/BluetoothKnown.swift: var known = BluetoothKnown(bytes: bytes, source: source, at: at, keyboard: file.keyboard)",
        ])
        XCTAssertEqual(try lines(containing: "replaced(by:").filter { $0.contains("/Bluetooth") }, [
            "Hi75AppSupport/BluetoothDesk.swift: keep(run.outcome.isDone ? known.replaced(by: target, at: date(), on: channel.keyboard) : run.outcome == .changed ? written.outdated() : written)",
        ])
        XCTAssertEqual(try lines(containing: "adopt("), [
            "Hi75AppSupport/BluetoothDesk.swift: adopt(block, at: date)", "Hi75AppSupport/BluetoothDesk.swift: private func adopt(_ block: ReceiverBlock, at date: Date) {",
        ])
        XCTAssertEqual(try lines(containing: "keep(").filter { $0.contains("/BluetoothDesk") }, [
            "Hi75AppSupport/BluetoothDesk.swift: if presence == .wired, known != nil { keep(nil) } else if isKnownUnsaved { keep(known) }",
            "Hi75AppSupport/BluetoothDesk.swift: case .writeStarted: if known != nil { keep(nil) }",
            "Hi75AppSupport/BluetoothDesk.swift: if known != nil { keep(nil) }", // at every packet over the receiver
            "Hi75AppSupport/BluetoothDesk.swift: keep(BluetoothKnown(block, at: date))",
            "Hi75AppSupport/BluetoothDesk.swift: if let known, !known.isStale, !known.agrees(with: read) { keep(known.outdated()) }",
            "Hi75AppSupport/BluetoothDesk.swift: private func keep(_ new: BluetoothKnown?) {",
            "Hi75AppSupport/BluetoothDesk.swift: lock.withLock { keep(nil) }",
            "Hi75AppSupport/BluetoothDesk.swift: keep(run.outcome.isDone ? known.replaced(by: target, at: date(), on: channel.keyboard) : run.outcome == .changed ? written.outdated() : written)",
            "Hi75AppSupport/BluetoothDesk.swift: private func restore(_ old: BluetoothKnown?) { if let old { keep(old) } }",
        ])
        XCTAssertEqual(try lines(containing: "bluetooth-known"), ["Hi75Core/WirelessSettingsFile.swift: public static let name = \"bluetooth-known.json\""])
        XCTAssertEqual(try lines(containing: "WirelessSettingsFile."), [
            "Hi75AppSupport/BluetoothKnown.swift: static let fileName = WirelessSettingsFile.name", "Hi75AppSupport/BluetoothKnown.swift: WirelessSettingsFile.remove(in: directory)",
            "Hi75Core/CLI.swift: if command.mayWrite { WirelessSettingsFile.remove(in: context.supportDirectory) }",
        ])
        XCTAssertEqual(try lines(containing: "BluetoothKnownStore("), ["Hi75AppSupport/BluetoothDesk.swift: knownStore = BluetoothKnownStore(directory: directory)"])
        // Nothing of the cable's in any file for Bluetooth, and nothing for Bluetooth in the files of the cable.
        for name in ["ValidatedConfig", "ConfigBlock", "ConfigWriter", "ConfigEdit", "PaletteWriter", "Backup.", "BackupKeeper", "Transport", "Controller", "Hi75USB"] {
            XCTAssertEqual(try lines(containing: name).filter { $0.contains("/Bluetooth") }, [], name)
            XCTAssertFalse(try lines(containing: name).isEmpty, "control: \(name)")
        }
        XCTAssertEqual(try lines(containing: "BluetoothKnown").filter { !$0.hasPrefix("Hi75AppSupport/Bluetooth") }, [
            "Hi75AppSupport/WirelessReading.swift: init(_ known: BluetoothKnown) {", // single numbers for the page
        ])
    }

    /// From reads to frames: each step can only be made from the one before it, in one file; and neither
    /// chain takes a step of the other, but for the whole read that lends packets 3 and 7.
    func testABlockForBluetoothIsMadeInOneWay() throws {
        let text = code(try XCTUnwrap(sources()["Hi75AppSupport/BluetoothConfig.swift"]))
        XCTAssertEqual(try matches(#"^ {4}((?:\w+ )*init\b.*) \{"#, in: text), [
            "init(connectionID: UInt64)", // BluetoothGathering
            "init(_ block: ReceiverBlock, readAt date: Date)", // BluetoothCarrier
            "init(_ kind: Kind, _ packets: [Int] = [])", // BluetoothProblem
            "private init(bytes: [UInt8], origins: [Origin], gathered: Gathered?)", // BluetoothBlock
            "init(_ block: BluetoothBlock)", "init(_ block: BluetoothBlock, effect edit: ([UInt8]) throws -> [UInt8]) throws", // BluetoothTarget
            "init(_ known: BluetoothKnown, lighting edit: ([UInt8]) throws -> [UInt8]) throws", // the same
            "init(_ target: BluetoothTarget, for order: BluetoothOrder, fresh: [WirelessReading.BluetoothConfig]) throws", // BluetoothReadyTarget
            "fileprivate init(index: Int, payload: ArraySlice<UInt8>)", // BluetoothPacket
        ])
        for (call, expected) in [
            ("BluetoothBlock(", [
                "BluetoothConfig.swift: BluetoothBlock(bytes: known.bytes, origins: Array(repeating: .known, count: PartialWirelessConfig.packetCount), gathered: nil)",
                "BluetoothConfig.swift: return .success(BluetoothBlock(",
            ]),
            ("BluetoothBlock.make(", ["BluetoothDesk.swift: made: BluetoothBlock.make(from: gathering, carrier, at: situation.now))"]),
            ("BluetoothCarrier(", ["BluetoothDesk.swift: carrier = .success(BluetoothCarrier(block, readAt: date))"]),
            ("BluetoothReadyTarget(", ["BluetoothWriter.swift: let ready = try BluetoothReadyTarget(target, for: order, fresh: fresh)"]),
            ("BluetoothTarget(", [
                "BluetoothDesk.swift: let target = try BluetoothTarget(known) { try editing.lighting(change, on: $0) }",
                "BluetoothLab.swift: plan.changesEffect ? try BluetoothTarget(block, effect: editing.otherEffect) : BluetoothTarget(block)",
            ]),
            ("BluetoothPacket(", [
                "BluetoothConfig.swift: func packet(_ index: Int) -> BluetoothPacket { BluetoothPacket(index: index, payload: target.bytes[ReceiverTarget.range(ofPacket: index)]) }",
            ]),
        ] { XCTAssertEqual(try lines(containing: call), expected.map { "Hi75AppSupport/" + $0 }, call) }
        for type in ["BluetoothGathering", "BluetoothCarrier", "BluetoothBlock", "BluetoothTarget", "BluetoothReadyTarget", "BluetoothPacket"] {
            let declared = try sources().values.flatMap { try matches(#"\b((?:struct|extension|class)\s+"# + type + #"\b[^{]*)\{"#, in: code($0)) }
            XCTAssertEqual(declared.count, 1, type)
            XCTAssertFalse(declared[0].contains("Codable") || declared[0].contains("Decodable"), type)
            XCTAssertEqual(try lines(containing: type).filter { $0.contains("/Receiver") && !$0.contains("/ReceiverJournal") }, [], "the receiver's side does not know \(type)")
        }
        for name in ["ReceiverBaseline", "ReceiverTarget(", "ReceiverPacket(", "ReceiverWriter", "ReceiverChannel", "withReceiver"] {
            XCTAssertEqual(try lines(containing: name).filter { $0.contains("/Bluetooth") }, [], name)
        }
        // The carrier is a whole read of this run of the app: it comes with a line of the log, and not from the census's file.
        XCTAssertEqual(try lines(containing: "case .block(let block)").filter { $0.contains("Desk") }, [
            "Hi75AppSupport/BluetoothDesk.swift: case .block(let block):",
            "Hi75AppSupport/ReceiverDesk.swift: if case .block(let block) = entry { census.keep(block, readAt: date) }",
        ])
        XCTAssertEqual(try lines(containing: ".block(").filter { $0.contains("log(") || $0.contains("note(") }, ["Hi75AppSupport/ReceiverRead.swift: log(.block(block))"])
        // What is remembered of a run is no way in either, and its file has one user.
        XCTAssertEqual(try lines(containing: "bluetooth-write"), ["Hi75AppSupport/BluetoothLab.swift: static let fileName = \"bluetooth-write.json\""])
        XCTAssertEqual(try lines(containing: "BluetoothStore("), ["Hi75AppSupport/BluetoothDesk.swift: store = BluetoothStore(directory: directory)"])
        XCTAssertEqual(try lines(containing: "BluetoothDesk("), [
            "Hi75AppSupport/ReceiverDesk.swift: bluetooth = BluetoothDesk(directory: directory, setting: setting, editing: editing, journal: journal)",
        ])
        // Nothing in this build takes the lock away.
        XCTAssertEqual(try lines(containing: "isLocked").filter { $0.contains("/Bluetooth") }, [
            "Hi75AppSupport/BluetoothDesk.swift: public let isLocked: Bool",
            "Hi75AppSupport/BluetoothDesk.swift: isOnBluetooth: false, isOn: false, isLocked: false, isUnsaved: false, reads: 0,",
            "Hi75AppSupport/BluetoothDesk.swift: guard !memory.isLocked, memory.unclear != nil || memory.review != nil else { return }", // the cable ends no lock
            "Hi75AppSupport/BluetoothDesk.swift: guard !facts.memory.isLocked else { throw BluetoothRefusal.locked }",
            "Hi75AppSupport/BluetoothDesk.swift: if memory.isLocked { return .locked }",
            "Hi75AppSupport/BluetoothDesk.swift: isOnBluetooth: situation.presence == .bluetooth, isOn: facts.isOn, isLocked: facts.memory.isLocked, isUnsaved: facts.isUnsaved,",
            "Hi75AppSupport/BluetoothLab.swift: var isLocked = false",
            "Hi75AppSupport/BluetoothLab.swift: if run.verdict.locks { isLocked = true }",
            "Hi75AppSupport/BluetoothLab.swift: if run.outcome == .unexpected { isLocked = true }",
            "Hi75AppSupport/BluetoothLab.swift: if strays == [] { self.unclear = nil } else { (isLocked, lockedFor) = (true, strays) }",
            "Hi75AppSupport/BluetoothLab.swift: if check == nil || check?.kind == .other { isLocked = true }",
            "Hi75AppSupport/BluetoothLab.swift: return BluetoothMemory(isLocked: true)",
            "Hi75AppSupport/BluetoothLab.swift: if memory.running != nil { memory.isLocked = true }",
        ])
    }

    /// The journal is written and never read. Nothing in it, and nothing the lab remembers, can become
    /// a backup or be sent.
    func testTheJournalIsNoBackup() throws {
        XCTAssertEqual(try lines(containing: "wireless-writes"), ["Hi75AppSupport/ReceiverJournal.swift: public static let fileName = \"wireless-writes.jsonl\""])
        XCTAssertEqual(try lines(containing: "wireless-lab"), ["Hi75AppSupport/ReceiverLab.swift: public static let fileName = \"wireless-lab.json\""])
        XCTAssertEqual(try lines(containing: "ReceiverJournal.fileName") + lines(containing: "LabStore.fileName"), [])
        let journal = code(try XCTUnwrap(sources()["Hi75AppSupport/ReceiverJournal.swift"]))
        for reading in ["contentsOf: url", "forReading", "JSONDecoder", "JSONSerialization", "readToEnd", "forUpdating"] {
            XCTAssertFalse(journal.contains(reading), reading)
        }
        XCTAssertEqual(try matches(#"\b(struct (?:Entry|Attempt|Look): \w+)"#, in: journal), ["struct Attempt: Encodable", "struct Look: Encodable", "struct Entry: Encodable"])
        XCTAssertEqual(try lines(containing: "FileHandle("), ["Hi75AppSupport/ReceiverJournal.swift: let file = try FileHandle(forWritingTo: url)"])
        // Hi75Core, where backups are listed and restored, knows neither file, nor does the restore take
        // anything but the id of a backup.
        for name in ["Journal", "LabStore", "LabMemory"] {
            XCTAssertEqual(try lines(containing: name).filter { !$0.hasPrefix("Hi75App") }, [], name)
            XCTAssertFalse(try lines(containing: name).isEmpty, "control: \(name)")
        }
        // What the lab remembers of a block is compared, and nothing else.
        XCTAssertEqual(try lines(containing: "lastIntended"), [
            "Hi75AppSupport/ReceiverDesk.swift: $0.lastIntended = .init(experiment: experiment.rawValue, block: ReceiverBlock.hex(target.bytes))",
            "Hi75AppSupport/ReceiverDesk.swift: guard let last = memory.lastIntended, let bytes = ReceiverBlock.bytes(ofHex: last.block), bytes.count == block.bytes.count else { return nil }",
            "Hi75AppSupport/ReceiverLab.swift: var lastIntended: Intended?",
        ])
    }

    /// The image that is given away can write over the air. What makes that acceptable: every switch is
    /// off until the user turns it on, and the guides in the image tell the reader about it.
    func testAnImageWithWirelessWritingStartsWithEverySwitchOff() throws {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: package.appendingPathComponent("Scripts/make-dmg.sh"), encoding: .utf8)
        XCTAssertEqual(try lines(containing: "hasExperimentalWirelessWriting"), ["Hi75Core/Storage.swift: static let hasExperimentalWirelessWriting = true"])
        XCTAssertTrue(ToolInfo.hasExperimentalWirelessWriting, "with `receiverLighting` and `labRun` in the app")

        let check = try XCTUnwrap(script.range(of: #"""
        experimental="$(sed -n 's/^ *static let hasExperimentalWirelessWriting = \(.*\)$/\1/p' "$package/Sources/Hi75Core/Storage.swift")"
        [[ "$experimental" == "true" || "$experimental" == "false" ]] || fail "hasExperimentalWirelessWriting in Storage.swift is neither a plain true nor a plain false (got '$experimental')"
        if [[ "$experimental" == "true" ]]; then
            for guide in "$package"/Guides/*.txt; do
                for word in Bluetooth 2.4G; do
                    grep -qF "$word" "$guide" || fail "this build can write without the cable, and $guide does not mention $word"
                done
            done
        fi

        """#))
        // Before anything is made, copied or removed.
        for command in ["rm -rf", "mkdir", "ditto", "hdiutil", "codesign"] {
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(script.range(of: command)).lowerBound, check.upperBound, command)
        }
        for old in ["no image is made", "0.10.0"] { XCTAssertFalse(script.contains(old), old) }

        // Every switch there is, found by looking and not by name, so that a new one is held to the same.
        func switches(_ experiments: Experiments) throws -> [String: Bool] {
            let found = try Mirror(reflecting: experiments).children.map { (try XCTUnwrap($0.label), try XCTUnwrap($0.value as? Bool, "a switch that is no Bool")) }
            return Dictionary(uniqueKeysWithValues: found)
        }
        func decoded(_ object: [String: Any]) throws -> [String: Bool] {
            try switches(JSONDecoder().decode(Experiments.self, from: JSONSerialization.data(withJSONObject: object)))
        }
        XCTAssertEqual(try switches(Experiments(receiverWrites: true)).filter(\.value).map(\.key), ["receiverWrites"], "control: one that is on is seen")

        let fresh = try switches(Experiments())
        let off = fresh.mapValues { _ in false }
        XCTAssertEqual(fresh, off)
        XCTAssertEqual(try decoded([:]), off)

        // The keys as they are in the file. Each is really read: with a plain true all are on.
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(Experiments())) as? [String: Any]).keys.sorted()
        XCTAssertEqual(keys, fresh.keys.sorted())
        XCTAssertEqual(try decoded(Dictionary(uniqueKeysWithValues: keys.map { ($0, true) })), fresh.mapValues { _ in true })
        let garbage: [Any] = ["true", "yes", 1, NSNull(), [true], ["on": true]]
        for value in garbage {
            XCTAssertEqual(try decoded(Dictionary(uniqueKeysWithValues: keys.map { ($0, value) })), off, "\(value)")
        }

        let folder = package.appendingPathComponent("Guides")
        let guides = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "txt" }
        XCTAssertEqual(guides.count, 2)
        for guide in guides {
            let text = try String(contentsOf: guide, encoding: .utf8)
            for word in ["Bluetooth", "2.4G"] { XCTAssertTrue(text.contains(word), "\(guide.lastPathComponent): \(word)") }
        }
    }

    /// PRIVACY: an executable names the folder it was built in, and so its owner. It is taken out, and
    /// neither script makes anything to give away without reading every file for it.
    func testNothingGivenAwayNamesTheMachineItWasBuiltOn() throws {
        let scripts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Scripts")
        func script(_ name: String) throws -> String { try String(contentsOf: scripts.appendingPathComponent(name), encoding: .utf8) }
        // Where a line starts with this command. Exactly once, unless the first of several is asked for.
        func place(_ command: String, in text: String, isFirst: Bool = false) throws -> Int {
            let found = text.components(separatedBy: "\n").enumerated().filter { $1.trimmingCharacters(in: .whitespaces).hasPrefix(command) }.map(\.offset)
            if !isFirst { XCTAssertEqual(found.count, 1, command) }
            return try XCTUnwrap(found.first, command)
        }

        let app = try script("make-app.sh"), image = try script("make-dmg.sh")
        for text in [app, image] {
            let sourced = try place(#"source "$package/Scripts/scan-paths.sh""#, in: text)
            XCTAssertLessThan(sourced, try place("require_no_paths", in: text, isFirst: true))
            XCTAssertLessThan(try place(#"checkout="$(cd "$package/.." && pwd)""#, in: text), try place("require_no_paths", in: text, isFirst: true))
        }
        let strip = try place(#"strip -x "$binary""#, in: app)
        XCTAssertGreaterThan(strip, try place(#"cp "$bin/hi75ctl""#, in: app))
        XCTAssertLessThan(strip, try place("codesign", in: app, isFirst: true))
        let control = try place(#"require_scan_sees "$bin/Hi75App" "$checkout""#, in: app)
        let gate = try place(#"require_no_paths "$app" "$checkout""#, in: app)
        XCTAssertLessThan(strip, control)
        XCTAssertLessThan(control, gate)
        for command in [#"rm -rf "$dist"#, #"mv "$app""#, #"rm -rf "$left_over""#] { XCTAssertLessThan(gate, try place(command, in: app), command) }

        let first = try place(#"require_no_paths "$app" "$checkout""#, in: image)
        for command in ["rm -rf", "mkdir", "ditto", "hdiutil"] { XCTAssertLessThan(first, try place(command, in: image, isFirst: true), command) }
        let staged = try place(#"require_no_paths "$stage" "$checkout""#, in: image)
        XCTAssertGreaterThan(staged, try place(#"cp "$package/../$notices" "$stage/"#, in: image))
        XCTAssertLessThan(staged, try place("hdiutil create", in: image))

        // Raw, every file, and for all four; the login name is asked for and not written down.
        let scan = try script("scan-paths.sh")
        let code = scan.components(separatedBy: "\n").filter { !$0.hasPrefix("#") }.joined(separator: "\n")
        XCTAssertTrue(code.contains(#"LC_ALL=C /usr/bin/grep -a -q -F -e "${needles[$i]}" -- "$file" || status=$?"#))
        XCTAssertEqual(code.components(separatedBy: "grep").count, 2, "one way of looking")
        XCTAssertTrue(code.contains(#"local needles=("$2" "/Users/" "$HOME" "$(id -un)")"#))
        XCTAssertTrue(code.contains(#"done < <(find "$root" -type f -print0)"#))
        XCTAssertFalse(code.contains("strings"))
        for text in [app, image, scan] { XCTAssertEqual(try matches(#"/Users/(\w+)"#, in: text), [], "somebody's home folder") }
    }

    /// PRIVACY: what can be written to `wireless.log`, case by case. Text or raw bytes would go red here.
    func testTheLogTakesOnlyTypedFacts() throws {
        let text = code(try XCTUnwrap(sources()["Hi75AppSupport/WirelessLog.swift"]))
        XCTAssertEqual(try matches(#"^ {4}(case \w.*)$"#, in: text), [
            "case started", "case presence(WirelessPresence)", "case access(WirelessAccess)", "case accessRequested(granted: Bool)",
            "case readStarted(WirelessReadReason)", "case notOpened(WirelessOpenFailure)", "case requested(WirelessRead, status: Int32)",
            "case postponed(WirelessRead)", "case battery(WirelessBattery, latency: TimeInterval)",
            "case config(packets: [Int], latency: TimeInterval)",
            // Text made of the payload of config packets, and numbers and counts of the same; see `testAPartialConfigCannotReachAWriter`.
            "case bluetoothConfig(PartialWirelessConfig.LoggedBytes)", "case censusRead(Int, CensusReport.Read)", "case censusEnded(CensusReport)",
            "case noReply(WirelessRead)", "case asleep",
            "case configAttempt(Int, packets: [Int], first: TimeInterval?, total: TimeInterval)", "case block(ReceiverBlock)",
            "case event(WirelessEvent)", "case writeStarted(ReceiverWriteKind)", "case packetSent(ReceiverPacket, send: Int, status: Int32)",
            "case packetAnswered(ReceiverPacket, ReceiverPacket.Answer?, latency: TimeInterval)", "case labRead(LabExperiment, number: Int)",
            "case writeEnded(ReceiverWriteKind, ReceiverVerdict)",
            "case bluetoothWriteStarted(BluetoothOrder)", "case bluetoothPacketSent(BluetoothPacket, status: Int32)",
            "case bluetoothPacketAnswered(BluetoothPacket, ReceiverPacket.Answer?, latency: TimeInterval)",
            "case bluetoothRead(BluetoothOrder, number: Int)", "case bluetoothWriteEnded(BluetoothOrder, BluetoothEnd?)",
            "case bluetoothReviewed",
        ])
        XCTAssertEqual(try matches(#"\b(func .*) \{$"#, in: text), [
            "func what(_ answer: ReceiverPacket.Answer?, _ latency: TimeInterval) -> String", "func append(_ entry: WirelessLogEntry, at date: Date)",
        ])
        XCTAssertEqual(try lines(containing: "WirelessLog(").count, 1)
        XCTAssertEqual(try lines(containing: "wireless.log"), ["Hi75AppSupport/WirelessLog.swift: public static let fileName = \"wireless.log\""])
        XCTAssertEqual(try lines(containing: "write(to:").filter { $0.contains("/Wireless") }, [
            "Hi75AppSupport/WirelessLog.swift: try? (kept + line).write(to: url, options: .atomic)",
        ])
        // The one entry with a whole frame: an answer to a packet of a write, checked before it is one.
        XCTAssertEqual(try lines(containing: "OtherReply(").sorted(), [
            "Hi75AppSupport/ReceiverConfig.swift: if packet.command != WirelessWrite.config.rawValue || packet.hasError { return .refusal(OtherReply(frame)) }",
            "Hi75AppSupport/ReceiverConfig.swift: return packet.index == index ? .different(OtherReply(frame)) : nil",
        ])
        let config = code(try XCTUnwrap(sources()["Hi75AppSupport/ReceiverConfig.swift"]))
        XCTAssertEqual(try matches(#"struct OtherReply\b[^{]*\{\s*private let frame: \[UInt8\]\s*(.*) \{ self\.frame = frame \}"#, in: config), ["fileprivate init(_ frame: [UInt8])"])
        // The packet numbers come from frames that passed every check.
        XCTAssertEqual(try lines(containing: ".config(packets:").filter { !$0.contains("case ") }, [
            "Hi75AppSupport/WirelessReading.swift: log(.config(packets: read.config.packets, latency: first.at - sentAt))",
        ])
    }
}
