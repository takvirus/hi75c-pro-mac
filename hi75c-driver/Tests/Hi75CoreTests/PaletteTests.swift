import XCTest

@testable import Hi75Core

final class PaletteTests: XCTestCase {
    private var folder: TemporaryFolder!
    private let edit = PaletteEdit.setColour(effect: 1, slot: 0, rgb: [0x10, 0x20, 0x30])
    private let target = Fixture.realPalette([21: 0x10, 22: 0x20, 23: 0x30])
    private var backups: [Backup.Entry] { Backup.list(root: Backup.root(in: folder.url)) }
    private var originalFile: URL { folder.url.appendingPathComponent("original-palette.bin") }

    override func setUpWithError() throws { folder = try TemporaryFolder() }
    override func tearDown() { folder = nil }

    private func writer(_ keyboard: MockKeyboard) -> PaletteWriter {
        PaletteWriter(
            transport: keyboard, supportDirectory: folder.url, now: { Fixture.date }, sleep: keyboard.sleep,
            criticalSection: .unguarded)
    }

    private func failure(_ keyboard: MockKeyboard, line: UInt = #line) throws -> WriteFailure {
        var found: WriteFailure?
        XCTAssertThrowsError(try writer(keyboard).apply(edit), line: line) {
            if case .paletteVerificationFailed(let failure) = $0 as? Hi75Error { found = failure }
        }
        return try XCTUnwrap(found, line: line)
    }

    private let beforeWrite: [MockKeyboard.Call] = [.read(.model), .read(.config), .read(.palette)]
    private func attempt(_ bytes: [UInt8]) -> [MockKeyboard.Call] {
        [.writePalette(bytes), .sleep(0.120), .read(.palette)]
    }
    private let retry: [MockKeyboard.Call] = [.sleep(0.250), .read(.palette)]

    // MARK: Layout and validation

    func testTheRealDumpIs23FactoryRowsAndATail() {
        // The sha256 in the meta.json of the backups that `probe` made from the real keyboard.
        XCTAssertEqual(Hex.sha256(Fixture.realPalette), "62b21235ecd236004142f79846532160bfeebf8bf9cd01efd89ea2a3e3c6177e")
        for row in 0..<23 { XCTAssertEqual(Array(Fixture.realPalette[PaletteLayout.rowOffsets(row)]), PaletteLayout.factoryRow) }
        XCTAssertEqual(PaletteLayout.colourOffsets, 0..<483)
        XCTAssertNil(PaletteLayout.problem(in: Fixture.realPalette))
    }

    func testImplausiblePalettesAreRefusedAndNeverWrittenOver() throws {
        var bad: [String: [UInt8]] = [
            "zeros": Array(repeating: 0, count: 512), "ones": Array(repeating: 0xFF, count: 512),
            "a counting pattern": Fixture.palette,
            "shifted": [0] + Fixture.realPalette.dropLast(), "shifted back": Fixture.realPalette.dropFirst() + [0],
            "colours without a tail": Array(Fixture.realPalette[..<483]) + Array(repeating: 0, count: 29),
        ]
        for row in 0..<23 {
            bad["row \(row) black"] = Fixture.realPalette(Dictionary(uniqueKeysWithValues: PaletteLayout.rowOffsets(row).map { ($0, 0) }))
        }
        for offset in Array(483...488) + [506, 507] { bad["mark \(offset)"] = Fixture.realPalette([offset: 0x77]) }
        for (name, bytes) in bad {
            let keyboard = MockKeyboard()
            keyboard.palette = bytes
            for edit in [edit, .restore(try SavedPalette(Fixture.realPalette))] {
                XCTAssertThrowsError(try writer(keyboard).apply(edit), name) {
                    XCTAssertEqual(($0 as? Hi75Error)?.code, "palette_invalid", name)
                }
            }
            XCTAssertEqual(keyboard.paletteWrites, [], name)
            XCTAssertThrowsError(try SavedPalette(bytes), name)
        }
        for count in [0, 511, 513] { XCTAssertThrowsError(try SavedPalette(Array(repeating: 1, count: count))) }
        XCTAssertEqual(bad.count, 6 + 23 + 8)
        XCTAssertEqual(backups, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalFile.path))
    }

    func testAColourChangesExactlyItsThreeBytes() throws {
        let current = try Fixture.validatedPalette()
        for effect in FirmwareEffects.adjustable {
            for slot in 0...6 {
                let start = 21 * effect + 3 * slot
                let edit = PaletteEdit.setColour(effect: effect, slot: slot, rgb: [0x12, 0x34, 0x56])
                let result = try edit.result(from: current)
                XCTAssertEqual(result.bytes, Fixture.realPalette([start: 0x12, start + 1: 0x34, start + 2: 0x56]))
                XCTAssertNoThrow(try DiffGuard.check(from: current.bytes, to: result.bytes, allowed: edit.allowedOffsets()))
            }
        }
    }

    func testValuesOutOfRangeAreRefused() throws {
        let current = try Fixture.validatedPalette()
        for effect in Array(-2...300) where !FirmwareEffects.adjustable.contains(effect) {
            XCTAssertThrowsError(try PaletteEdit.setColour(effect: effect, slot: 0, rgb: [1, 2, 3]).result(from: current), "\(effect)")
        }
        for slot in [-1, 7, 255] { XCTAssertThrowsError(try PaletteEdit.setColour(effect: 1, slot: slot, rgb: [1, 2, 3]).result(from: current)) }
        for rgb in [[], [1, 2], [1, 2, 3, 4]] as [[UInt8]] {
            XCTAssertThrowsError(try PaletteEdit.setColour(effect: 1, slot: 0, rgb: rgb).result(from: current))
        }
    }

    /// Whatever is allowed, the 29 bytes after the colours never change.
    func testDiffGuardRejectsEveryStrayPaletteOffset() {
        for offset in 0..<512 {
            let result = Fixture.realPalette([offset: ~Fixture.realPalette[offset]])
            let others = Set(0..<512).subtracting([offset])
            XCTAssertThrowsError(try DiffGuard.check(from: Fixture.realPalette, to: result, allowed: others)) {
                XCTAssertEqual($0 as? Hi75Error, .paletteEditOutOfBounds([offset]))
            }
            if offset < 483 {
                XCTAssertNoThrow(try DiffGuard.check(from: Fixture.realPalette, to: result, allowed: [offset]))
            } else {
                XCTAssertThrowsError(try DiffGuard.check(from: Fixture.realPalette, to: result, allowed: [offset]))
            }
        }
    }

    // MARK: Writing

    func testHappyPathBacksUpBothBlocksAndKeepsTheOriginal() throws {
        let keyboard = MockKeyboard()
        guard case .written(let palette, let changes, let id) = try writer(keyboard).apply(edit) else { return XCTFail("not written") }
        XCTAssertEqual(palette.bytes, target)
        XCTAssertEqual(keyboard.palette, target)
        XCTAssertEqual(changes.map(\.offset), [21, 22, 23])
        XCTAssertEqual(keyboard.calls, beforeWrite + attempt(target))
        XCTAssertEqual(backups.map(\.id), [id])
        XCTAssertEqual(backups[0].config, Fixture.real.block)
        XCTAssertEqual(try Backup.loadPalette(id: id, root: Backup.root(in: folder.url)).bytes, Fixture.realPalette)
        XCTAssertEqual(try Data(contentsOf: originalFile), Data(Fixture.realPalette))

        XCTAssertEqual(try writer(keyboard).apply(edit), .unchanged(palette))
        XCTAssertEqual(keyboard.paletteWrites.count, 1)
        XCTAssertEqual(backups.count, 1)
    }

    func testBackupAndOriginalAreOnDiskBeforeTheWrite() throws {
        let keyboard = MockKeyboard()
        keyboard.onTransfer = { [self] in
            let isSaved = backups.first?.meta.files.keys.sorted() == ["config.bin", "palette.bin"]
                && (try? Data(contentsOf: originalFile)) == Data(Fixture.realPalette)
            XCTAssertEqual(isSaved, !keyboard.paletteWrites.isEmpty)
        }
        try writer(keyboard).apply(edit)
        XCTAssertEqual(keyboard.paletteWrites.count, 1)
    }

    func testTheOriginalIsNeverReplaced() throws {
        let keyboard = MockKeyboard()
        for value: UInt8 in 1...4 { try writer(keyboard).apply(.setColour(effect: 2, slot: 1, rgb: [value, 0, 0])) }
        XCTAssertEqual(keyboard.paletteWrites.count, 4)
        XCTAssertEqual(try Data(contentsOf: originalFile), Data(Fixture.realPalette))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).sorted(), ["backups", "original-palette.bin"])

        // A damaged one stops the write, and stays as it is.
        try Data([1, 2, 3]).write(to: originalFile)
        XCTAssertThrowsError(try writer(keyboard).apply(edit)) { XCTAssertEqual(($0 as? Hi75Error)?.code, "file_error") }
        XCTAssertEqual(keyboard.paletteWrites.count, 4)
        XCTAssertEqual(try Data(contentsOf: originalFile), Data([1, 2, 3]))
    }

    func testAFolderThatCannotBeWrittenMeansNoWrite() throws {
        try Data().write(to: folder.url.appendingPathComponent("backups"))
        let keyboard = MockKeyboard()
        XCTAssertThrowsError(try writer(keyboard).apply(edit)) { XCTAssertEqual(($0 as? Hi75Error)?.code, "file_error") }
        XCTAssertEqual(keyboard.calls, beforeWrite)
    }

    func testRestoreTakesTheColoursAndKeepsTheTailOfNow() throws {
        let keyboard = MockKeyboard()
        keyboard.palette = Fixture.realPalette([0: 9, 21: 8, 482: 7, 495: 0x44]) // 495 is in the tail
        let saved = try SavedPalette(Fixture.realPalette([30: 5, 495: 0x55]))
        try writer(keyboard).apply(.restore(saved))
        XCTAssertEqual(keyboard.palette, Fixture.realPalette([30: 5, 495: 0x44]))
        XCTAssertEqual(keyboard.paletteWrites.count, 1)
    }

    func testABuggyEditIsStoppedByTheDiffGuard() throws {
        let keyboard = MockKeyboard()
        var broken = writer(keyboard)
        broken.compute = { _, current in try current.settingColour(effect: 1, slot: 1, rgb: [1, 2, 3]) }
        XCTAssertThrowsError(try broken.apply(edit)) { XCTAssertEqual($0 as? Hi75Error, .paletteEditOutOfBounds([24, 25, 26])) }
        XCTAssertEqual(keyboard.calls, beforeWrite)
        XCTAssertEqual(backups, [])
    }

    func testAnotherModelOrABadConfigIsNeverWritten() {
        let other = MockKeyboard()
        other.modelID = 0x9B
        XCTAssertThrowsError(try writer(other).apply(edit)) { XCTAssertEqual($0 as? Hi75Error, .wrongModel(0x9B)) }
        XCTAssertEqual(other.calls, [.read(.model)])
        let damaged = MockKeyboard()
        damaged.readsWithoutTrailer = 1
        XCTAssertThrowsError(try writer(damaged).apply(edit)) { XCTAssertEqual($0 as? Hi75Error, .badTrailer([0, 0])) }
        XCTAssertEqual(damaged.paletteWrites, [])
    }

    // MARK: Failed verification

    func testOneLateReadBackIsRetriedNotUndone() throws {
        let keyboard = MockKeyboard()
        keyboard.readFailuresAfterWrite = 1
        try writer(keyboard).apply(edit)
        XCTAssertEqual(keyboard.calls, beforeWrite + attempt(target) + retry)
    }

    func testIgnoredWriteIsReportedAndTheOriginalWrittenBack() throws {
        let keyboard = MockKeyboard()
        keyboard.ignoresWrites = true
        let failure = try failure(keyboard)
        XCTAssertTrue(failure.restoredOriginal)
        XCTAssertEqual(failure.differences.map(\.offset), [21, 22, 23])
        XCTAssertEqual(keyboard.calls, beforeWrite + attempt(target) + retry + attempt(Fixture.realPalette))
        let text = Hi75Error.paletteVerificationFailed(failure).vi
        XCTAssertTrue(text.contains("pal[21] cần 0x10, đọc lại được 0xFF"), text)
        XCTAssertTrue(text.contains("Đã trả bảng màu về"), text)
    }

    /// Every one of the 512 bytes is compared, the tail included.
    func testCorruptionOfAnyByteIsNoticedAndUndone() throws {
        for offset in 0..<512 {
            let keyboard = MockKeyboard()
            keyboard.writesToCorrupt = 1
            keyboard.corruptPaletteOffset = offset
            let failure = try failure(keyboard)
            XCTAssertEqual(failure.differences.map(\.offset), [offset])
            XCTAssertTrue(failure.restoredOriginal)
            XCTAssertEqual(keyboard.palette, Fixture.realPalette)
        }
    }

    func testPersistentCorruptionIsNotCalledRestored() throws {
        let keyboard = MockKeyboard()
        keyboard.writesToCorrupt = .max
        let failure = try failure(keyboard)
        XCTAssertFalse(failure.restoredOriginal)
        XCTAssertEqual(keyboard.paletteWrites, [target, Fixture.realPalette], "undone once, not in a loop")
        let text = Hi75Error.paletteVerificationFailed(failure).vi
        XCTAssertTrue(text.contains("KHÔNG xác nhận được"), text)
        XCTAssertTrue(text.hasSuffix("hi75ctl palette-restore \(failure.backupID)"), text)
    }

    func testFailureAtEveryTransfer() throws {
        var outcomes: [String] = []
        for unplugged in [false, true] {
            for n in 1...6 {
                let keyboard = MockKeyboard()
                if unplugged { keyboard.unpluggedFromTransfer = n } else { keyboard.failingTransfer = n }
                do {
                    try writer(keyboard).apply(edit)
                    XCTAssertEqual(keyboard.palette, target)
                    outcomes.append("ok")
                } catch Hi75Error.paletteVerificationFailed(let failure) {
                    if failure.restoredOriginal { XCTAssertEqual(keyboard.palette, Fixture.realPalette) }
                    XCTAssertNotNil(failure.cause)
                    outcomes.append(failure.restoredOriginal ? "restored" : "unknown")
                } catch {
                    XCTAssertEqual(keyboard.paletteWrites, [])
                    outcomes.append("before write")
                }
            }
        }
        XCTAssertEqual(outcomes, [
            "before write", "before write", "before write", "restored", "ok", "ok",
            "before write", "before write", "before write", "unknown", "unknown", "ok",
        ])
    }

    // MARK: Command line

    private func harness(_ keyboard: MockKeyboard) throws -> Harness {
        let harness = try Harness()
        harness.keyboard = keyboard
        harness.devices = [.wired]
        return harness
    }

    func testPaletteCommandMarksTheRowsThatChanged() throws {
        let keyboard = MockKeyboard()
        keyboard.palette = target
        let harness = try harness(keyboard)
        XCTAssertEqual(harness.run("palette"), 0, harness.errors.joined())
        XCTAssertTrue(harness.output.contains(" 1  102030 00FF00 0000FF FFFF00 FF00FF 00FFFF FFFFFF  ← khác màu gốc của hãng"), harness.text)
        XCTAssertTrue(harness.output.contains(" 2  FF0000 00FF00 0000FF FFFF00 FF00FF 00FFFF FFFFFF"))
        XCTAssertEqual(harness.output.filter { $0.contains("khác màu gốc") }.count, 1)
        XCTAssertEqual(harness.output.filter { $0.range(of: #"^[ 12]\d  [0-9A-F]{6} "#, options: .regularExpression) != nil }.count, 23)
        // An unsound one is shown and called that.
        keyboard.palette = Array(repeating: 0, count: 512)
        XCTAssertEqual(harness.run("palette"), 4)
    }

    func testSetAndRestoreFromTheCommandLine() throws {
        let keyboard = MockKeyboard()
        let harness = try harness(keyboard)
        XCTAssertEqual(harness.run("palette-restore", "original"), 4, "nothing was ever written")
        XCTAssertEqual(harness.run("palette-set", "--effect", "1", "--slot", "0", "--rgb", "102030"), 0, harness.errors.joined())
        XCTAssertEqual(keyboard.palette, target)
        XCTAssertTrue(harness.output.contains("pal[21] 0xFF → 0x10"), harness.text)
        let id = try XCTUnwrap(Backup.list(root: Backup.root(in: harness.directory)).first).id
        XCTAssertTrue(harness.text.contains("hi75ctl palette-restore \(id)"))
        for name in [id, "original"] {
            XCTAssertEqual(harness.run("palette-set", "--rgb", "aBcDeF", "--slot", "6", "--effect", "18"), 0)
            XCTAssertEqual(harness.run("palette-restore", name), 0, harness.errors.joined())
            XCTAssertEqual(keyboard.palette, Fixture.realPalette)
        }
        XCTAssertEqual(keyboard.writes, [], "the config is left alone")
        for (effect, slot) in [("0", "0"), ("9", "0"), ("19", "0"), ("1", "7")] {
            XCTAssertEqual(harness.run("palette-set", "--effect", effect, "--slot", slot, "--rgb", "102030"), 64)
        }
    }

    func testUnsoundPaletteBackupsAreRefused() throws {
        let root = Backup.root(in: folder.url)
        func make(_ palette: [UInt8]?) throws -> String {
            try Backup.write(
                modelID: 0xA3, config: Fixture.real.block, palette: palette, label: BackupLabel(reason: .manual), root: root, date: Fixture.date
            ).lastPathComponent
        }
        let damaged = try make(Fixture.realPalette)
        try Data(target).write(to: root.appendingPathComponent(damaged).appendingPathComponent("palette.bin"))
        for id in [try make(nil), try make(Fixture.palette), damaged] {
            XCTAssertThrowsError(try Backup.loadPalette(id: id, root: root)) { XCTAssertEqual(($0 as? Hi75Error)?.code, "backup_invalid") }
        }
        XCTAssertThrowsError(try Backup.loadPalette(id: "../x", root: root))
        XCTAssertEqual(try Backup.loadPalette(id: make(target), root: root).bytes, target) // control
    }

    func testKeyboardCommands() throws {
        let keyboard = MockKeyboard()
        let harness = try harness(keyboard)
        XCTAssertEqual(harness.run("keyboard"), 0)
        XCTAssertEqual(harness.output.map { $0.components(separatedBy: " (")[0] }, [
            "cfg[24] hẹn giờ ngủ: 2", "cfg[26] chế độ núm: 0", "cfg[3] chống dội phím: 2",
        ])
        XCTAssertEqual(harness.run("keyboard-set", "--sleep", "40"), 0)
        XCTAssertEqual(harness.run("keyboard-set", "--knob", "1"), 0)
        XCTAssertEqual(keyboard.writes, [Fixture.real([24: 40]).bytes, Fixture.real([24: 40, 26: 1]).bytes])
        XCTAssertEqual(harness.run("keyboard-set", "--sleep", "41"), 64)
        XCTAssertEqual(harness.run("keyboard-set", "--knob", "2"), 64)
        XCTAssertEqual(keyboard.writes.count, 2)
    }
}
