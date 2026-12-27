import XCTest

@testable import Hi75Core

final class ControllerTests: XCTestCase {
    private var folder: TemporaryFolder!
    private var keyboard: MockKeyboard!
    private var devices: [USBDeviceID] = [.wired]
    private var opened = 0
    private var calibrationFile: URL { folder.url.appendingPathComponent("calibration.json") }
    private var backups: URL { folder.url.appendingPathComponent("backups") }
    private let hex = Hex.compact(Fixture.real.bytes)

    override func setUpWithError() throws {
        folder = try TemporaryFolder()
        keyboard = MockKeyboard()
        devices = [.wired]
        opened = 0
    }

    private func controller() -> Controller {
        Controller(
            openTransport: { [unowned self] in
                opened += 1
                guard devices.contains(.wired) else { throw Hi75Error.deviceNotFound }
                return keyboard
            },
            listDevices: { [unowned self] in devices }, supportDirectory: folder.url,
            now: { Fixture.date }, sleep: { [keyboard] in keyboard!.sleep($0) })
    }

    private func call(_ method: String, _ json: String = "{}") throws -> Any {
        try JSONSerialization.jsonObject(with: controller().handle(method: method, paramsJSON: Data(json.utf8)))
    }

    private func object(_ method: String, _ json: String = "{}") throws -> [String: Any] {
        try XCTUnwrap(call(method, json) as? [String: Any])
    }

    /// The rows of `listBackups`.
    private func listed() throws -> [[String: Any]] { try XCTUnwrap(object("listBackups")["backups"] as? [[String: Any]]) }

    private func assertCode(_ code: String, _ method: String, _ json: String = "{}", line: UInt = #line) {
        XCTAssertThrowsError(try call(method, json), line: line) {
            XCTAssertEqual(($0 as? Hi75Error)?.code, code, "\($0)", line: line)
        }
    }

    private func calibrate() throws { _ = try call("calibrationSave", Fixture.json(Fixture.evidence(faster: nil))) }

    /// Parameters that work on the mock, for every method there is.
    private func validParameters(_ method: Controller.Method) -> String {
        switch method {
        case .status, .readState, .snapshot, .listBackups, .backUpNow, .restorePalette: return "{}"
        case .calibrationAnalyze:
            let after = Hex.compact(Fixture.real([78: 3]).bytes)
            return #"{"before":"\#(hex)","after":"\#(after)","kind":"brightness"}"#
        case .calibrationSave: return Fixture.json(Fixture.evidence(64))
        case .setLighting: return #"{"effectId":5,"brightness":2,"speed":1,"color":6}"#
        case .setSleepTimer: return #"{"value":4}"#
        case .setKnobMode: return #"{"value":1}"#
        case .setPaletteColour: return #"{"effectId":5,"slot":3,"rgb":"00ff80"}"#
        case .resetPaletteColour: return #"{"effectId":5,"slot":3}"#
        case .restoreBackup: return #"{"id":"saved"}"#
        }
    }

    private func makeBackup(_ config: ValidatedConfig = Fixture.real, model: UInt8 = 0xA3) throws {
        let made = try Backup.write(
            modelID: model, config: config.block, palette: nil, label: BackupLabel(reason: .manual), root: backups, date: Fixture.date)
        let target = backups.appendingPathComponent("saved")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: made, to: target)
    }

    // MARK: Contract

    func testEveryMethodReturnsExactlyTheContractKeys() throws {
        let state: Set = ["effectId", "rawHex", "trailerOK", "settings", "slots", "palette"]
        let calibration: Set = ["slotBase", "brightnessMax", "speedFasterIsHigher", "measuredAt"]
        let expected: [Controller.Method: Set<String>] = [
            .status: ["connection", "dongle", "model", "osMode", "calibration", "backups", "originalPalette", "version"],
            .readState: state, .setLighting: state, .restoreBackup: state,
            .setSleepTimer: state, .setKnobMode: state,
            .setPaletteColour: state, .resetPaletteColour: state, .restorePalette: state,
            .snapshot: ["rawHex"],
            .calibrationAnalyze: [
                "ok", "slotBase", "offset", "from", "to", "effectId", "speedFasterIsHigher", "message",
            ],
            .calibrationSave: calibration,
            .listBackups: ["backups", "original", "automaticLimit"],
            .backUpNow: ["id", "createdAt", "reason", "effectId", "selfTestState", "isManual"],
        ]
        XCTAssertEqual(Set(Controller.Method.allCases.map(\.rawValue)), [
            "status", "readState", "snapshot", "calibrationAnalyze", "calibrationSave", "setLighting",
            "setSleepTimer", "setKnobMode", "setPaletteColour", "resetPaletteColour", "restorePalette",
            "listBackups", "backUpNow", "restoreBackup",
        ])
        try makeBackup()
        try OriginalPalette.keep(Fixture.validatedPalette(), in: folder.url)
        for calibrated in [false, true] { // null must keep its key
            if calibrated { try calibrate() }
            for method in Controller.Method.allCases {
                if method == .setLighting || method == .setPaletteColour, !calibrated { continue }
                if method == .calibrationSave, !calibrated { continue }
                let reply = try call(method.rawValue, validParameters(method))
                XCTAssertEqual(Set(try XCTUnwrap(reply as? [String: Any]).keys), expected[method], method.rawValue)
            }
        }
        let nested = try XCTUnwrap(object("status")["calibration"] as? [String: Any])
        XCTAssertEqual(Set(nested.keys), calibration)
        let slot = try XCTUnwrap((object("readState")["slots"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(slot.keys), ["effect", "brightness", "speed", "color"])
        let settings = try XCTUnwrap(object("readState")["settings"] as? [String: Any])
        XCTAssertEqual(Set(settings.keys), ["sleepTimer", "knobMode", "debounce"])
        let colours = try XCTUnwrap((object("readState")["palette"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(colours.keys), ["effect", "colours"])
        XCTAssertEqual(Set(try XCTUnwrap((colours["colours"] as? [[String: Any]])?.first).keys), ["rgb", "isFactory"])
        XCTAssertEqual(try listed().first.map { Set($0.keys) }, expected[.backUpNow], "a row of the list is what backUpNow returns")
        try FileManager.default.removeItem(at: backups) // null must keep its key here, too
        try Data().write(to: OriginalBackup.url(in: folder.url))
        XCTAssertEqual(try object("listBackups")["original"] as? NSDictionary, ["state": "damaged", "id": NSNull(), "createdAt": NSNull()])
    }

    /// Behaviour, not text: of every method there is, with parameters that work and full access,
    /// these three write the palette and no other does. A new method needs parameters above to
    /// compile, and goes red here when it reaches the palette.
    func testExactlyThreeMethodsWriteThePalette() throws {
        try calibrate()
        try makeBackup(Fixture.real([10: 2]))
        try OriginalPalette.keep(Fixture.validatedPalette(), in: folder.url)
        var offsets: [Controller.Method: Set<Int>] = [:]
        var configWriters: Set<Controller.Method> = []
        for method in Controller.Method.allCases {
            keyboard = MockKeyboard()
            keyboard.palette = Fixture.realPalette.enumerated().map { $0 < 483 ? $1 ^ 0x55 : $1 } // every colour is changed
            let before = keyboard.palette
            _ = try call(method.rawValue, validParameters(method))
            if !keyboard.writes.isEmpty { configWriters.insert(method) }
            guard !keyboard.paletteWrites.isEmpty else { continue }
            offsets[method] = Set(before.indices.filter { before[$0] != keyboard.palette[$0] })
        }
        let slot: Set = [114, 115, 116] // effect 5, slot 3
        XCTAssertEqual(offsets, [.setPaletteColour: slot, .resetPaletteColour: slot, .restorePalette: Set(0..<483)])
        XCTAssertEqual(configWriters, [.setLighting, .setSleepTimer, .setKnobMode, .setPaletteColour, .restoreBackup], "control")
    }

    // MARK: Keyboard settings

    /// The bytes as they are, whatever they hold, without a calibration.
    func testStateCarriesTheThreeSettingsAsTheyAre() throws {
        for value in UInt8.min...UInt8.max {
            for (name, offset) in [("sleepTimer", 24), ("knobMode", 26), ("debounce", 3)] {
                keyboard = MockKeyboard(Fixture.real([3: 101, 24: 102, 26: 103].merging([offset: value]) { $1 }))
                let settings = try XCTUnwrap(object("readState")["settings"] as? [String: Int])
                XCTAssertEqual(settings, ["sleepTimer": 102, "knobMode": 103, "debounce": 101].merging([name: Int(value)]) { $1 })
            }
        }
        keyboard.config[127] = 0
        XCTAssertTrue(try object("readState")["settings"] is NSNull)
    }

    func testSettingsAreWrittenWithoutACalibration() throws {
        for (method, offset, good, bad) in [
            ("setSleepTimer", 24, Array(0...40), [-1, 41, 255, 256]), ("setKnobMode", 26, [0, 1], [-1, 2, 255, 256]),
        ] {
            for value in good {
                keyboard = MockKeyboard(Fixture.real([offset: 99]))
                let state = try object(method, #"{"value":\#(value)}"#)
                XCTAssertEqual(keyboard.writes, [Fixture.real([offset: UInt8(value)]).bytes])
                XCTAssertEqual((state["settings"] as? [String: Int])?[offset == 24 ? "sleepTimer" : "knobMode"], value)
            }
            keyboard = MockKeyboard()
            for value in bad { assertCode("out_of_range", method, #"{"value":\#(value)}"#) }
            for json in ["{}", #"{"value":null}"#, #"{"value":"1"}"#, #"{"value":1.5}"#, #"{"value":1,"offset":3}"#] {
                assertCode("invalid_params", method, json)
            }
            XCTAssertEqual(keyboard.writes, [])
        }
        XCTAssertEqual(
            try listed().compactMap { ($0["reason"] as? [String: String])?["vi"] }.reduce(into: Set()) { $0.insert($1) },
            ["Trước khi đổi hẹn giờ ngủ", "Trước khi đổi chế độ núm"])
    }

    func testStatus() throws {
        var status = try object("status")
        XCTAssertEqual(status["connection"] as? String, "wired")
        XCTAssertEqual(status["dongle"] as? Bool, false)
        XCTAssertEqual(status["model"] as? String, "A3")
        XCTAssertTrue(status["calibration"] is NSNull)
        XCTAssertEqual(status["backups"] as? Int, 0)
        XCTAssertEqual(status["version"] as? String, ToolInfo.version)

        try calibrate()
        try makeBackup()
        devices = [.dongle]
        opened = 0
        status = try object("status")
        XCTAssertEqual(status["connection"] as? String, "none")
        XCTAssertEqual(status["dongle"] as? Bool, true)
        XCTAssertTrue(status["model"] is NSNull)
        XCTAssertEqual(status["backups"] as? Int, 1)
        XCTAssertEqual(opened, 0, "the model is read only when wired")
        let calibration = try XCTUnwrap(status["calibration"] as? [String: Any])
        XCTAssertEqual(calibration["measuredAt"] as? String, "2027-01-15T08:00:00Z")
        XCTAssertTrue(calibration["speedFasterIsHigher"] is NSNull)
    }

    /// Whatever number the byte holds, known mode or not, for one config read more than before.
    func testStatusCarriesTheOSModeByteAsItIs() throws {
        for value in UInt8.min...UInt8.max {
            keyboard = MockKeyboard(Fixture.real([27: value]))
            opened = 0
            XCTAssertEqual(try object("status")["osMode"] as? Int, Int(value))
            XCTAssertEqual(keyboard.calls, [.read(.model), .read(.config)])
            XCTAssertEqual(opened, 1, "one turn")
        }
        XCTAssertEqual(OSMode.allCases.map(\.rawValue), [0, 1, 2, 3])
    }

    func testStatusHasNoOSModeWhenItCannotBeRead() throws {
        func check(_ name: String, mode: Int?, model: String?, line: UInt = #line, _ prepare: () -> Void) throws {
            keyboard = MockKeyboard(Fixture.real([27: 2]))
            devices = [.wired]
            prepare()
            let status = try object("status")
            XCTAssertEqual(status["osMode"] as? Int, mode, name, line: line)
            XCTAssertEqual(status["osMode"] is NSNull, mode == nil, name, line: line)
            XCTAssertEqual(status["model"] as? String, model, name, line: line)
        }
        try check("control: readable", mode: 2, model: "A3") {}
        try check("not wired", mode: nil, model: nil) { devices = [.dongle] }
        try check("model unreadable", mode: nil, model: nil) { keyboard.failingTransfer = 1 }
        try check("config unreadable", mode: nil, model: "A3") { keyboard.failingTransfer = 2 }
        try check("one bad trailer", mode: 2, model: "A3") { keyboard.readsWithoutTrailer = 1 }
        try check("two bad trailers", mode: nil, model: "A3") { keyboard.readsWithoutTrailer = 2 }
        try check("another model", mode: nil, model: "9B") { keyboard.modelID = 0x9B }
        XCTAssertEqual(keyboard.calls, [.read(.model)], "nothing more is read from another model")
    }

    func testReadStateAndSnapshot() throws {
        XCTAssertEqual(try object("snapshot")["rawHex"] as? String, hex)
        var state = try object("readState")
        XCTAssertEqual(state["rawHex"] as? String, hex)
        XCTAssertEqual(hex.count, 256)
        XCTAssertEqual(hex, hex.lowercased())
        XCTAssertEqual(state["effectId"] as? Int, 8)
        XCTAssertTrue(state["slots"] is NSNull)

        try calibrate()
        state = try object("readState")
        let slots = try XCTUnwrap(state["slots"] as? [[String: Int]])
        XCTAssertEqual(slots.map { $0["effect"] }, Array(1...18))
        XCTAssertEqual(slots[7], ["effect": 8, "brightness": 0, "speed": 3, "color": 7])
        XCTAssertEqual(slots[11], ["effect": 12, "brightness": 4, "speed": 2, "color": 7])

        keyboard.config[127] = 0
        state = try object("readState")
        XCTAssertEqual(state["trailerOK"] as? Bool, false)
        XCTAssertTrue(state["slots"] is NSNull)
        assertCode("bad_trailer", "snapshot")
        assertCode("bad_trailer", "setLighting", #"{"effectId":5}"#)
        XCTAssertEqual(keyboard.writes, [])
    }

    /// Both reads that feed the page: one more try when the trailer is bad, and only then.
    func testABadTrailerIsReadOnceMore() throws {
        try calibrate()
        let read: [MockKeyboard.Call] = [.read(.model), .read(.config)]
        let again: [MockKeyboard.Call] = [.sleep(0.150), .read(.config)]
        for method in ["readState", "snapshot"] {
            for (bad, expected) in [(0, read), (1, read + again), (2, read + again)] {
                keyboard = MockKeyboard()
                keyboard.readsWithoutTrailer = bad
                opened = 0
                let reply = Result { try call(method) as? [String: Any] }
                // The status and calibration calls are not in here: this keyboard is new.
                let palette: [MockKeyboard.Call] = method == "readState" ? [.read(.palette)] : []
                XCTAssertEqual(keyboard.calls, expected + palette, "\(method), \(bad) bad")
                XCTAssertEqual(opened, 1, "one turn")
                if bad < 2 {
                    XCTAssertEqual(try reply.get()?["rawHex"] as? String, hex, "\(method), \(bad) bad")
                } else if method == "readState" {
                    XCTAssertEqual(try reply.get()?["trailerOK"] as? Bool, false)
                } else {
                    XCTAssertThrowsError(try reply.get()) { XCTAssertEqual($0 as? Hi75Error, .badTrailer([0, 0])) }
                }
            }
        }
        // Through the same controller, a write is refused at the first bad read.
        keyboard = MockKeyboard()
        keyboard.readsWithoutTrailer = 1
        assertCode("bad_trailer", "setLighting", #"{"effectId":5}"#)
        XCTAssertEqual(keyboard.calls, read)
    }

    /// The slots keep their shape whatever effect runs, so the page can rely on 1...18.
    func testStateOnAnEffectThatDoesNotExist() throws {
        try calibrate()
        for id: UInt8 in [9, 14] {
            keyboard.config[10] = id
            let state = try object("readState")
            XCTAssertEqual(state["effectId"] as? Int, Int(id))
            XCTAssertEqual((state["slots"] as? [[String: Int]])?.map { $0["effect"] }, Array(1...18))
            assertCode("out_of_range", "setLighting", #"{"effectId":\#(id),"brightness":1}"#)
            assertCode("effect_not_adjustable", "setLighting", #"{"brightness":1}"#)
        }
        XCTAssertEqual(keyboard.writes, [])
    }

    func testSetLightingWritesAndReturnsTheNewState() throws {
        assertCode("not_calibrated", "setLighting", #"{"effectId":5}"#)
        XCTAssertEqual(keyboard.writes, [])
        try calibrate()
        let state = try object("setLighting", validParameters(.setLighting))
        let expected = Fixture.real([10: 5, 66: 2, 67: 0x16])
        XCTAssertEqual(state["rawHex"] as? String, Hex.compact(expected.bytes))
        XCTAssertEqual(state["effectId"] as? Int, 5)
        XCTAssertEqual((state["slots"] as? [[String: Int]])?[4], ["effect": 5, "brightness": 2, "speed": 1, "color": 6])
        XCTAssertEqual(keyboard.writes, [expected.bytes])
        assertCode("out_of_range", "setLighting", #"{"brightness":5}"#)
        XCTAssertEqual(keyboard.writes.count, 1)
    }

    func testAnalyzeAndSave() throws {
        var reply = try object("calibrationAnalyze", validParameters(.calibrationAnalyze))
        XCTAssertEqual(reply["ok"] as? Bool, true)
        XCTAssertEqual(reply["slotBase"] as? Int, 64)
        XCTAssertEqual(reply["offset"] as? Int, 78)
        XCTAssertEqual(reply["from"] as? Int, 4)
        XCTAssertEqual(reply["to"] as? Int, 3)
        XCTAssertEqual(reply["effectId"] as? Int, 8)
        XCTAssertTrue(reply["speedFasterIsHigher"] is NSNull)

        let faster = Hex.compact(Fixture.real([73: 0x47]).bytes).uppercased()
        reply = try object("calibrationAnalyze", #"{"before":"\#(hex)","after":"\#(faster)","kind":"speed"}"#)
        XCTAssertEqual(reply["slotBase"] as? Int, 58)
        XCTAssertEqual(reply["speedFasterIsHigher"] as? Bool, true)

        reply = try object("calibrationAnalyze", #"{"before":"\#(hex)","after":"\#(hex)","kind":"brightness"}"#)
        XCTAssertEqual(reply["ok"] as? Bool, false)
        for key in ["slotBase", "offset", "from", "to", "speedFasterIsHigher"] { XCTAssertTrue(reply[key] is NSNull, key) }
        XCTAssertFalse(try XCTUnwrap(reply["message"] as? [String: String])["vi"]?.isEmpty ?? true)

        for (before, kind) in [("", "speed"), (hex + "00", "speed"), ("zz" + hex.dropFirst(2), "speed"), (hex, "color")] {
            assertCode("invalid_params", "calibrationAnalyze", #"{"before":"\#(before)","after":"\#(hex)","kind":"\#(kind)"}"#)
        }
        let zeros = String(repeating: "0", count: 256)
        assertCode("bad_trailer", "calibrationAnalyze", #"{"before":"\#(zeros)","after":"\#(hex)","kind":"speed"}"#)

    }

    func testCalibrationIsConcludedFromTheEvidence() throws {
        for base in [58, 64] {
            for (maximum, faster): (Int, Bool?) in [(4, true), (9, false), (1, nil)] {
                let evidence = Fixture.evidence(base, max: maximum, faster: faster)
                let saved = try object("calibrationSave", Fixture.json(evidence))
                XCTAssertEqual(saved["slotBase"] as? Int, base)
                XCTAssertEqual(saved["brightnessMax"] as? Int, maximum)
                XCTAssertEqual(saved["speedFasterIsHigher"] as? Bool, faster)
                let file = try JSONSerialization.jsonObject(with: Data(contentsOf: calibrationFile)) as? [String: Any]
                let kept = try XCTUnwrap(file?["evidence"] as? [String: String])
                XCTAssertEqual(kept["maxSnapshot"], evidence.maxSnapshot)
                XCTAssertEqual(kept.count, faster == nil ? 3 : 5)
                XCTAssertEqual((try object("status")["calibration"] as? [String: Any])?["slotBase"] as? Int, base)
            }
        }
        XCTAssertEqual(keyboard.writes, [])
    }

    func testCalibrationWithoutSoundEvidenceIsRefused() throws {
        let good = Fixture.evidence() // effect 8, base 58: brightness at 72, speed at 73
        func evidence(
            before: String? = nil, after: String? = nil, max: String? = nil, speed: (String?, String?)? = nil
        ) -> String {
            Fixture.json(CalibrationEvidence(
                before: before ?? good.before, after: after ?? good.after, maxSnapshot: max ?? good.maxSnapshot,
                speedBefore: speed.map(\.0) ?? good.speedBefore, speedAfter: speed.map(\.1) ?? good.speedAfter))
        }
        let other = Fixture.evidence(64)
        let cases: [(String, String, String)] = [
            ("nothing changed", "calibration_inconclusive", evidence(after: good.before)),
            ("two bytes changed", "calibration_inconclusive", evidence(after: Fixture.hex([72: 1, 78: 3]))),
            ("two steps", "calibration_inconclusive", evidence(after: Fixture.hex([72: 2]))),
            ("not a slot", "calibration_inconclusive", evidence(after: Fixture.hex([30: 2]))),
            ("another effect at maximum", "calibration_inconclusive", evidence(max: Fixture.hex([10: 9, 72: 4]))),
            ("maximum below observed", "calibration_inconclusive", evidence(
                before: Fixture.hex([72: 3]), after: Fixture.hex([72: 4]), max: Fixture.hex([72: 3]))),
            ("maximum 0", "calibration_inconclusive", evidence(max: Fixture.hex([72: 0]))),
            ("maximum 10", "calibration_inconclusive", evidence(max: Fixture.hex([72: 10]))),
            ("speed on another base", "calibration_inconclusive", evidence(speed: (other.speedBefore, other.speedAfter))),
            ("speed unchanged", "calibration_inconclusive", evidence(speed: (good.speedBefore, good.speedBefore))),
            ("half a speed pair", "invalid_params", evidence(speed: (good.speedBefore, nil))),
            ("other half", "invalid_params", evidence(speed: (nil, good.speedAfter))),
            ("short dump", "invalid_params", evidence(max: String(good.maxSnapshot.dropLast(2)))),
            ("bad trailer", "bad_trailer", evidence(max: String(repeating: "0", count: 256))),
            ("the old parameters", "invalid_params", #"{"slotBase":58,"brightnessMax":4}"#),
        ]
        for (name, code, json) in cases {
            XCTAssertThrowsError(try call("calibrationSave", json), name) {
                XCTAssertEqual(($0 as? Hi75Error)?.code, code, name)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: calibrationFile.path), name)
        }
        assertCode("calibration_inconclusive", "calibrationSave", evidence(after: good.before))
        XCTAssertThrowsError(try call("calibrationSave", evidence(after: good.before))) {
            XCTAssertTrue($0.vi.contains("Không thấy byte nào thay đổi."), "the analyzer's reason")
        }

        // A file from before evidence was kept: not calibrated, so nothing is written either.
        try Data(#"{"slotBase":58,"brightnessMax":4,"measuredAt":"2026-12-26T00:00:00Z","modelID":"0xA3"}"#.utf8)
            .write(to: calibrationFile)
        XCTAssertTrue(try object("status")["calibration"] is NSNull)
        assertCode("not_calibrated", "setLighting", #"{"effectId":5}"#)
        XCTAssertEqual(keyboard.writes, [])
        XCTAssertNoThrow(try call("calibrationSave", evidence())) // positive control
    }

    func testBadRequests() throws {
        for method in ["", "Status", "writeConfig", "write", "palette"] { assertCode("unknown_method", method) }
        try calibrate()
        for json in [
            "[]", "5", "{", #"{"effectID":5}"#, #"{"effectId":"5"}"#, #"{"effectId":5.5}"#, #"{"colour":1}"#,
            #"{"effectId":99999999999999999999}"#,
        ] {
            assertCode("invalid_params", "setLighting", json)
        }
        assertCode("invalid_params", "calibrationSave", #"{"before":"\#(hex)"}"#)
        assertCode("invalid_params", "restoreBackup")
        assertCode("invalid_params", "status", #"{"x":1}"#)
        XCTAssertNoThrow(try controller().handle(method: "status", paramsJSON: Data()))
        XCTAssertEqual(keyboard.writes, [])
    }

    func testWrongModelFailsEveryCallButStatus() throws {
        try calibrate()
        try makeBackup()
        keyboard.modelID = 0x9B
        XCTAssertEqual(try object("status")["model"] as? String, "9B")
        for method in Controller.Method.allCases where method != .status {
            assertCode("wrong_model", method.rawValue, validParameters(method))
        }
        XCTAssertEqual(keyboard.writes, [])
        XCTAssertEqual(keyboard.paletteWrites, [])
    }

    func testWithoutAKeyboard() throws {
        try makeBackup()
        devices = []
        for method: Controller.Method in [.readState, .snapshot, .backUpNow, .setLighting, .setSleepTimer, .setKnobMode, .setPaletteColour, .resetPaletteColour, .restorePalette, .restoreBackup] {
            assertCode("device_not_found", method.rawValue, validParameters(method))
        }
        for method: Controller.Method in [.status, .listBackups, .calibrationAnalyze, .calibrationSave] {
            XCTAssertNoThrow(try call(method.rawValue, validParameters(method)))
        }
    }

    // MARK: Backups

    /// What the setup guide calls: the keyboard is read and nothing else, and what is saved can be
    /// restored, with its palette.
    func testBackUpNowSavesWhatTheKeyboardHoldsAndWritesNothingToIt() throws {
        keyboard = MockKeyboard(Fixture.real([10: 5, 24: 7]))
        keyboard.palette = Fixture.realPalette([21: 1])
        let reply = try object("backUpNow")
        XCTAssertEqual(keyboard.calls.filter(\.isTransfer), [.read(.model), .read(.config), .read(.palette)])
        XCTAssertEqual((reply["reason"] as? [String: String])?["en"], "Manual backup")
        XCTAssertEqual(reply["effectId"] as? Int, 5)
        XCTAssertEqual(reply["selfTestState"] as? Bool, false)
        let id = try XCTUnwrap(reply["id"] as? String)
        XCTAssertEqual(try Backup.load(id: id, root: backups).bytes, keyboard.config)
        XCTAssertEqual(try Backup.loadPalette(id: id, root: backups), try SavedPalette(keyboard.palette))
        XCTAssertEqual(reply["isManual"] as? Bool, true)
        XCTAssertEqual(try listed().first as? NSDictionary, reply as NSDictionary, "the same as in the list")
        XCTAssertEqual(try object("status")["backups"] as? Int, 1)
        // Once more in the same second: a second backup, not the first one written over.
        XCTAssertNotEqual(try object("backUpNow")["id"] as? String, id)
        XCTAssertEqual(try object("status")["backups"] as? Int, 2)
        XCTAssertEqual([keyboard.writes, keyboard.paletteWrites], [[], []])
        _ = try call("setSleepTimer", #"{"value":4}"#)
        XCTAssertEqual(keyboard.writes.count, 1, "control: a write is counted")
    }

    /// A block that did not arrive whole gets one more read, and is never saved.
    func testBackUpNowSavesNothingThatIsDamaged() throws {
        let saved = { [backups] in Backup.list(root: backups).count }
        keyboard.readsWithoutTrailer = 1
        _ = try call("backUpNow")
        XCTAssertEqual(saved(), 1, "the second read was good")
        keyboard.readsWithoutTrailer = 2
        assertCode("bad_trailer", "backUpNow")
        keyboard.palette = [UInt8](repeating: 0, count: 512)
        let before = keyboard.transferCount
        assertCode("palette_invalid", "backUpNow")
        XCTAssertEqual(keyboard.transferCount - before, 4, "model, config, and the palette twice")
        XCTAssertEqual(saved(), 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: backups.path).count, 1, "nothing half made either")
    }

    func testBackupsAreListedNewestFirst() throws {
        XCTAssertEqual(try listed().count, 0)
        let made: [(offset: Int, effect: Int, reason: BackupReason)] = [
            (0, 1, .manual), (60, 2, .beforeLighting), (60, 3, .beforeRestore), (-60, 4, .beforePalette),
        ]
        for (offset, effect, reason) in made {
            _ = try Backup.write(
                modelID: 0xA3, config: Fixture.real([10: UInt8(effect)]).block, palette: nil, label: BackupLabel(reason: reason),
                root: backups, date: Fixture.date.addingTimeInterval(Double(offset)))
        }
        // Neither an unfinished backup nor a stray file is listed.
        try FileManager.default.createDirectory(at: backups.appendingPathComponent("unfinished"), withIntermediateDirectories: true)
        try Data().write(to: backups.appendingPathComponent("file"))
        let list = try listed()
        XCTAssertEqual(list.map { $0["effectId"] as? Int }, [3, 2, 1, 4])
        XCTAssertEqual(list.map { ($0["reason"] as? [String: String])?["en"] }, [
            "Before restoring a backup", "Before changing the lighting", "Manual backup", "Before changing the palette",
        ])
        XCTAssertEqual(list[2]["createdAt"] as? String, "2027-01-15T08:00:00Z")
        XCTAssertEqual(try object("status")["backups"] as? Int, 4)
    }

    func testBackupMadeByTheFirstVersionCanBeRestored() throws {
        try makeBackup()
        let url = backups.appendingPathComponent("saved/meta.json")
        var meta = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertNotNil(meta.removeValue(forKey: "reason"))
        XCTAssertEqual(meta.removeValue(forKey: "selfTestState") as? Bool, false)
        try JSONSerialization.data(withJSONObject: meta).write(to: url)
        let listed = try XCTUnwrap(listed().first)
        XCTAssertEqual(listed["reason"] as? [String: String], ["vi": "Sao lưu thủ công", "en": "Manual backup"])
        XCTAssertEqual(listed["selfTestState"] as? Bool, false)
        XCTAssertEqual(listed["isManual"] as? Bool, true)
        keyboard.config = Fixture.real([10: 2, 3: 9]).bytes
        XCTAssertEqual(try object("restoreBackup", #"{"id":"saved"}"#)["rawHex"] as? String, hex)
        XCTAssertEqual(keyboard.config, Fixture.real.bytes)
        XCTAssertEqual(keyboard.writes.count, 1)
    }

    func testUnsoundBackupsAreRefused() throws {
        keyboard.config = Fixture.real([10: 2]).bytes
        let config = backups.appendingPathComponent("saved/config.bin")
        let meta = backups.appendingPathComponent("saved/meta.json")

        try makeBackup()
        var bytes = Fixture.real.bytes
        bytes[70] ^= 1
        try Data(bytes).write(to: config)
        assertCode("backup_invalid", "restoreBackup", #"{"id":"saved"}"#)
        try Data(Fixture.real.bytes.dropLast()).write(to: config)
        assertCode("backup_invalid", "restoreBackup", #"{"id":"saved"}"#)

        try makeBackup(model: 0x9B)
        assertCode("backup_invalid", "restoreBackup", #"{"id":"saved"}"#)

        // Bad trailer, but with a matching sha256.
        try makeBackup()
        bytes = Fixture.real.bytes
        bytes[127] = 0
        try Data(bytes).write(to: config)
        let text = try String(contentsOf: meta, encoding: .utf8)
        try text.replacingOccurrences(of: Hex.sha256(Fixture.real.bytes), with: Hex.sha256(bytes))
            .write(to: meta, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try Backup.load(id: "saved", root: backups)) {
            XCTAssertTrue($0.vi.contains("5A A5"), $0.vi)
        }
        assertCode("backup_invalid", "restoreBackup", #"{"id":"saved"}"#)
        XCTAssertEqual(keyboard.writes, [])
    }

    func testBackupIDCannotLeaveTheFolder() throws {
        try makeBackup()
        // Sound backups that a traversal would reach.
        let outside = folder.url.appendingPathComponent("x")
        try FileManager.default.copyItem(at: backups.appendingPathComponent("saved"), to: outside)
        try FileManager.default.createDirectory(at: backups.appendingPathComponent("a"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: outside, to: backups.appendingPathComponent("a/b"))
        try FileManager.default.createSymbolicLink(at: backups.appendingPathComponent("link"), withDestinationURL: outside)

        keyboard.config = Fixture.real([10: 2]).bytes
        for id in ["../x", "a/b", "..", ".", "", "saved/", "/etc", "a\\\\b", "saved\\n", "saved\\u0000", "%2e%2e"] {
            assertCode("backup_invalid", "restoreBackup", #"{"id":"\#(id)"}"#)
        }
        for id in ["link", "missing"] { assertCode("backup_not_found", "restoreBackup", #"{"id":"\#(id)"}"#) }
        XCTAssertEqual(keyboard.writes, [])
        XCTAssertNoThrow(try call("restoreBackup", #"{"id":"saved"}"#)) // positive control
        XCTAssertEqual(keyboard.writes.count, 1)
    }

    // MARK: Threads

    func testTransfersFromManyThreadsNeverOverlap() throws {
        try calibrate()
        try makeBackup()
        keyboard.transferDuration = 0.001
        let methods = Controller.Method.allCases.map { ($0.rawValue, Data(validParameters($0).utf8)) }
        let shared = [controller(), controller()] // the lock must cover separate instances too
        DispatchQueue.concurrentPerform(iterations: methods.count * 4) { i in
            let (method, json) = methods[i % methods.count]
            _ = try? shared[i % 2].handle(method: method, paramsJSON: json)
        }
        XCTAssertGreaterThan(keyboard.transferCount, methods.count * 4)
        XCTAssertEqual(keyboard.mostTransfersInFlight, 1)
    }
}
