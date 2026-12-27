import XCTest

@testable import Hi75Core

/// The three methods with which the page changes colours, and the colours in the state it reads.
final class ControllerPaletteTests: XCTestCase {
    private var folder: TemporaryFolder!
    private var keyboard: MockKeyboard!
    private var devices: [USBDeviceID] = [.wired]
    private var controller: Controller!
    private let withOwnColours = [1, 2, 4, 5, 6, 7, 8, 10, 11, 12, 13]
    private var backups: [Backup.Entry] { Backup.list(root: Backup.root(in: folder.url)) }
    private var paletteReads: Int { keyboard.calls.filter { $0 == .read(.palette) }.count }

    override func setUpWithError() throws {
        folder = try TemporaryFolder()
        devices = [.wired]
        try start(MockKeyboard())
    }

    private func start(_ keyboard: MockKeyboard, calibrated: Bool = true) throws {
        self.keyboard = keyboard
        controller = Controller(
            openTransport: { [unowned self] in
                guard devices.contains(.wired) else { throw Hi75Error.deviceNotFound }
                return self.keyboard
            },
            listDevices: { [unowned self] in devices }, supportDirectory: folder.url, now: { Fixture.date }, sleep: { _ in })
        if calibrated { _ = try controller.calibrationSave(Fixture.evidence()) }
    }

    private func code(_ work: () throws -> Any) -> String? {
        do { _ = try work(); return nil } catch { return (error as? Hi75Error)?.code ?? "\(error)" }
    }

    private func colour(_ state: StateReply, _ effect: Int, _ slot: Int) throws -> StateReply.EffectColours.Colour {
        try XCTUnwrap(state.palette?.first { $0.effect == effect }).colours[slot]
    }

    // MARK: What each method changes

    func testAColourGoesIntoItsSlotAndTheEffectUsesIt() throws {
        for effect in withOwnColours {
            for slot in 0...6 {
                try start(MockKeyboard())
                let state = try controller.setPaletteColour(effectId: effect, slot: slot, rgb: "0a0B0c")
                let start = 21 * effect + 3 * slot
                XCTAssertEqual(keyboard.paletteWrites, [Fixture.realPalette([start: 10, start + 1: 11, start + 2: 12])])
                let at = 58 + 2 * (effect - 1)
                let expected = Fixture.real([10: UInt8(effect), at + 1: Fixture.real.bytes[at + 1] & 0xF0 | UInt8(slot)])
                XCTAssertEqual(keyboard.writes, [expected.bytes], "one config write, only the effect and its colour")
                XCTAssertEqual(state.effectId, effect)
                XCTAssertEqual(state.slots?[effect - 1].color, slot)
                XCTAssertEqual(try colour(state, effect, slot), .init(rgb: "0a0b0c", isFactory: false))
                XCTAssertEqual(state.palette?.flatMap(\.colours).filter { !$0.isFactory }.count, 1)
            }
        }
    }

    func testResetWritesTheFactoryColourAndNothingElse() throws {
        for (slot, factory) in ["ff0000", "00ff00", "0000ff", "ffff00", "ff00ff", "00ffff", "ffffff"].enumerated() {
            try start(MockKeyboard())
            keyboard.palette = Fixture.realPalette([42 + 3 * slot: 7, 43 + 3 * slot: 7, 44 + 3 * slot: 7, 300: 9])
            XCTAssertEqual(try colour(controller.readState(), 2, slot), .init(rgb: "070707", isFactory: false))
            let state = try controller.resetPaletteColour(effectId: 2, slot: slot)
            XCTAssertEqual(keyboard.palette, Fixture.realPalette([300: 9]))
            XCTAssertEqual(try colour(state, 2, slot), .init(rgb: factory, isFactory: true))
            XCTAssertEqual(keyboard.writes, [])
        }
    }

    func testRestoreAllPutsTheOriginalBack() throws {
        XCTAssertEqual(try controller.status().originalPalette, .none)
        XCTAssertEqual(code { try self.controller.restorePalette() }, "backup_not_found")
        keyboard.palette = Fixture.realPalette([30: 5]) // not the factory's: the original is what was there
        _ = try controller.setPaletteColour(effectId: 1, slot: 0, rgb: "00ff80")
        _ = try controller.setPaletteColour(effectId: 13, slot: 6, rgb: "123456")
        XCTAssertEqual(try controller.status().originalPalette, .saved)
        let config = keyboard.config
        let state = try controller.restorePalette()
        XCTAssertEqual(keyboard.palette, Fixture.realPalette([30: 5]))
        XCTAssertEqual(keyboard.config, config, "the lighting settings stay")
        XCTAssertEqual(state.palette?.flatMap(\.colours).filter { !$0.isFactory }.count, 1)

        try Data([1]).write(to: OriginalPalette.url(in: folder.url))
        XCTAssertEqual(try controller.status().originalPalette, .damaged)
        XCTAssertEqual(code { try self.controller.restorePalette() }, "backup_invalid")
        XCTAssertEqual(keyboard.paletteWrites.count, 3)
    }

    // MARK: Refusals

    func testOnlyEffectsWithColoursOfTheirOwnAreAccepted() throws {
        XCTAssertEqual(FirmwareEffects.withOwnColours, withOwnColours)
        var accepted: [Int] = []
        for effect in -2...300 {
            let codes = [
                code { try self.controller.setPaletteColour(effectId: effect, slot: 0, rgb: "010203") },
                code { try self.controller.resetPaletteColour(effectId: effect, slot: 0) },
            ]
            if codes == [nil, nil] { accepted.append(effect) } else { XCTAssertEqual(codes, ["out_of_range", "out_of_range"], "\(effect)") }
        }
        XCTAssertEqual(accepted, withOwnColours)
        XCTAssertEqual(try controller.readState().palette?.map(\.effect), withOwnColours)
    }

    func testBadValuesAreRefusedBeforeAnyWrite() throws {
        for slot in [-1, 7, 255] {
            XCTAssertEqual(code { try self.controller.setPaletteColour(effectId: 1, slot: slot, rgb: "010203") }, "out_of_range")
            XCTAssertEqual(code { try self.controller.resetPaletteColour(effectId: 1, slot: slot) }, "out_of_range")
        }
        for rgb in ["", "0102", "01020304", "#010203", "01020g", "010 03"] {
            XCTAssertEqual(code { try self.controller.setPaletteColour(effectId: 1, slot: 0, rgb: rgb) }, "invalid_params", rgb)
        }
        for json in ["{}", #"{"effectId":1,"slot":0}"#, #"{"effectId":1,"slot":0,"rgb":5}"#, #"{"effectId":1,"slot":0,"rgb":"010203","offset":3}"#] {
            XCTAssertEqual(code { try self.controller.handle(method: "setPaletteColour", paramsJSON: Data(json.utf8)) }, "invalid_params", json)
        }
        // Without a calibration the effect could not be told to use the colour.
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("calibration.json"))
        XCTAssertEqual(code { try self.controller.setPaletteColour(effectId: 1, slot: 0, rgb: "010203") }, "not_calibrated")
        XCTAssertEqual(keyboard.paletteWrites, [])
        XCTAssertEqual(keyboard.writes, [])
        XCTAssertEqual(backups, [])
    }

    // MARK: Failures

    /// Whatever transfer fails, the error says which of the two writes is in the keyboard.
    func testFailureAtEveryTransferIsReportedTruthfully() throws {
        try start(MockKeyboard())
        _ = try controller.setPaletteColour(effectId: 1, slot: 0, rgb: "010203")
        let transfers = keyboard.transferCount
        XCTAssertGreaterThan(transfers, 10, "control")
        var seen: Set<String> = []
        for n in 1...transfers {
            for unplugged in [false, true] {
                try start(MockKeyboard())
                if unplugged { keyboard.unpluggedFromTransfer = n } else { keyboard.failingTransfer = n }
                let isNew = keyboard.palette != Fixture.realPalette
                XCTAssertFalse(isNew)
                let found = code { try self.controller.setPaletteColour(effectId: 1, slot: 0, rgb: "010203") }
                seen.insert(found ?? "ok")
                let isStored = keyboard.palette == Fixture.realPalette([21: 1, 22: 2, 23: 3])
                let isSelected = keyboard.config[10] == 1 && keyboard.config[59] & 0x0F == 0
                switch found {
                case nil: XCTAssertTrue(isStored && isSelected, "\(n)")
                case "colour_not_selected": XCTAssertTrue(isStored, "\(n)")
                case "palette_verification_failed": XCTAssertFalse(isSelected, "\(n)") // the message says whether it was undone
                default: XCTAssertFalse(isStored || isSelected, "\(n): \(found!)")
                }
            }
        }
        XCTAssertEqual(seen, ["ok", "usb_error", "palette_verification_failed", "colour_not_selected"])
    }

    func testTheSecondWriteFailingIsSaidAndTheNextReadShowsTheNewColour() throws {
        keyboard.onTransfer = { [unowned self] in keyboard.ignoresWrites = !keyboard.paletteWrites.isEmpty && !keyboard.writes.isEmpty }
        XCTAssertThrowsError(try controller.setPaletteColour(effectId: 1, slot: 0, rgb: "010203")) {
            guard case .colourNotSelected = $0 as? Hi75Error else { return XCTFail("\($0)") }
            XCTAssertTrue($0.vi.contains("Màu mới đã nằm trong bàn phím"), $0.vi)
        }
        keyboard.onTransfer = {}
        let state = try controller.readState()
        XCTAssertEqual(try colour(state, 1, 0).rgb, "010203")
        XCTAssertEqual(state.effectId, 8)
    }

    // MARK: When the palette is read

    func testThePaletteIsReadOncePerConnectionAndAfterAWriteFromElsewhere() throws {
        func poll(_ times: Int = 5) throws -> [StateReply] {
            try (0..<times).map { _ in _ = try controller.status(); return try controller.readState() }
        }
        XCTAssertTrue(try poll().allSatisfy { $0.palette != nil })
        XCTAssertEqual(paletteReads, 1)

        _ = try controller.setLighting(effectId: 5)
        _ = try controller.setSleepTimer(value: 4)
        _ = try poll()
        XCTAssertEqual(keyboard.writes.count, 2, "control")
        XCTAssertEqual(paletteReads, 1, "a config write is no reason")

        _ = try controller.setPaletteColour(effectId: 5, slot: 1, rgb: "010203")
        XCTAssertEqual(try colour(poll()[0], 5, 1).rgb, "010203")
        XCTAssertEqual(paletteReads, 3, "the writer's own two")

        // `hi75ctl palette-set`, in another process.
        try PaletteWriter(
            transport: keyboard, supportDirectory: folder.url, now: { Fixture.date }, sleep: { _ in }, criticalSection: .unguarded
        ).apply(.setColour(effect: 5, slot: 1, rgb: [9, 9, 9]))
        XCTAssertEqual(try colour(poll()[0], 5, 1).rgb, "090909")
        XCTAssertEqual(paletteReads, 3 + 2 + 1)

        // Changed on another computer, meanwhile unplugged from this one.
        devices = []
        _ = try controller.status()
        devices = [.wired]
        keyboard.palette = Fixture.realPalette
        XCTAssertEqual(try poll()[0].palette?.flatMap(\.colours).filter { !$0.isFactory }.count, 0)
        XCTAssertEqual(paletteReads, 7)
    }

    /// The rest of the state still arrives, and the reading is not tried forever.
    func testAnUnreadablePaletteIsNullAndTriedThreeTimes() throws {
        keyboard.palette = Array(repeating: 0, count: 512)
        for _ in 0..<10 {
            let state = try controller.readState()
            XCTAssertNil(state.palette)
            XCTAssertNotNil(state.slots)
        }
        XCTAssertEqual(paletteReads, 3)
        XCTAssertEqual(code { try self.controller.setPaletteColour(effectId: 1, slot: 0, rgb: "010203") }, "palette_invalid")
        XCTAssertEqual(keyboard.paletteWrites, [])
    }
}
