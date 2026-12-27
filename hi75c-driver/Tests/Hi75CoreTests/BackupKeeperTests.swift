import Foundation
import XCTest

@testable import Hi75Core

/// The backups are the user's way back, and this is the only code that deletes one. Everything here
/// works in temporary folders.
final class BackupKeeperTests: XCTestCase {
    private var folder: TemporaryFolder!
    private var keyboard: MockKeyboard!
    private var date = Fixture.date
    private var root: URL { Backup.root(in: folder.url) }
    private var note: URL { OriginalBackup.url(in: folder.url) }

    override func setUpWithError() throws { try start() }

    /// A new support folder, already calibrated.
    private func start() throws {
        folder = try TemporaryFolder()
        keyboard = MockKeyboard()
        date = Fixture.date
        try CalibrationStore(url: folder.url.appendingPathComponent("calibration.json")).save(Fixture.calibration())
    }

    /// As after a launch: nothing is remembered but what is on disk.
    private func controller(isCheck: Bool = false) -> Controller {
        Controller(
            openTransport: { [unowned self] in keyboard }, listDevices: { [.wired] }, supportDirectory: folder.url,
            now: { [unowned self] in date }, sleep: { _ in }, isCheck: isCheck)
    }

    private func ago(_ minutes: Int) -> Date { Fixture.date.addingTimeInterval(Double(-60 * minutes)) }

    @discardableResult
    private func add(_ minutesAgo: Int, _ reason: BackupReason = .beforeLighting, palette: Bool = false) throws -> String {
        try Backup.write(
            modelID: 0xA3, config: Fixture.real.block, palette: palette ? Fixture.realPalette : nil,
            label: BackupLabel(reason: reason, isSelfTestState: reason == .selfTestState), root: root, date: ago(minutesAgo)
        ).lastPathComponent
    }

    /// Changes `meta.json`; nil removes a key.
    private func edit(_ id: String, _ changes: [String: Any?]) throws {
        let url = root.appendingPathComponent(id).appendingPathComponent("meta.json")
        var meta = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        for (key, value) in changes { if let value { meta[key] = value } else { meta.removeValue(forKey: key) } }
        try JSONSerialization.data(withJSONObject: meta).write(to: url)
    }

    /// As the versions before 0.8.0 stored it; nil: as 0.1.0 did.
    private func makeOld(_ id: String, _ sentence: String?) throws { try edit(id, ["reasonCode": nil, "reason": sentence]) }

    private var ids: Set<String> { Set(Backup.list(root: root).map(\.id)) }

    /// Every file, folder and link below `url`, with what it holds.
    private func tree(_ url: URL) throws -> [String: String] {
        var tree: [String: String] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: url.path) {
            let full = url.appendingPathComponent(path).path
            if let link = try? FileManager.default.destinationOfSymbolicLink(atPath: full) { tree[path] = "link to " + link } else {
                tree[path] = (try? Data(contentsOf: URL(fileURLWithPath: full))).map { Hex.sha256($0) } ?? "folder"
            }
        }
        return tree
    }

    private func setMode(_ mode: Int, _ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    /// A write that always changes something: 0 and 1 in turn.
    @discardableResult
    private func write() throws -> StateReply { try controller().setKnobMode(value: keyboard.config[26] == 0 ? 1 : 0) }

    // MARK: Which ones may go

    /// A fixed sequence, so that a failure can be repeated.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private struct Made { let entry: Backup.Entry; let isAutomatic: Bool; let age: (Int, Int) }

    /// Reasons in every way they were ever stored, and some nobody knows. `age` grows with time.
    private func population(_ count: Int, _ dice: inout Dice) -> [Made] {
        var seen: [Int: Int] = [:]
        return (0..<count).map { _ in
            let minute = Int.random(in: 0..<max(count, 1), using: &dice) // several in the same second
            seen[minute, default: 0] += 1
            let copy = seen[minute]!
            let reason = BackupReason.allCases.randomElement(using: &dice)!
            let stored: (code: String?, sentence: String?, isAutomatic: Bool) = [
                (reason.rawValue, reason.text.vi, reason != .manual), (nil, reason.text.vi, reason != .manual),
                (reason.rawValue, nil, reason != .manual), (reason.rawValue, nil, reason != .manual),
                (nil, nil, false), (nil, "Của tôi", false), ("from_a_later_version", reason.text.vi, false),
            ].randomElement(using: &dice)!
            let id = Storage.fileStamp(ago(-minute)) + (copy == 1 ? "" : "-\(copy)")
            return Made(
                entry: Backup.Entry(
                    id: id,
                    meta: BackupMeta(
                        modelID: "0xA3", timestamp: Storage.isoStamp(ago(-minute)), toolVersion: "0.0.0", reasonCode: stored.code,
                        reason: stored.sentence, selfTestState: nil, files: [:]),
                    config: Fixture.real.block),
                isAutomatic: stored.isAutomatic, age: (minute, copy))
        }
    }

    func testWhatMayBeDeletedOverGeneratedPopulations() {
        var dice = Dice(state: 7)
        var (empty, full, sparedOne, originalOne) = (0, 0, 0, 0)
        for size in Array(0...30) + Array(stride(from: 95, to: 420, by: 1)) {
            let made = population(size, &dice)
            let entries = made.map(\.entry)
            XCTAssertEqual(Set(entries.map(\.id)).count, size, "control: ids are unique")
            let original = made.min { $0.age < $1.age }?.entry.id ?? "none"
            let spared = Set(entries.map(\.id).filter { _ in Int.random(in: 0..<20, using: &dice) == 0 })
            let result = BackupRule.surplus(of: entries, original: original, sparing: spared)

            let automatic = made.filter(\.isAutomatic).sorted { $0.age > $1.age }.map(\.entry.id)
            XCTAssertFalse(result.contains(original))
            XCTAssertTrue(result.isDisjoint(with: made.filter { !$0.isAutomatic }.map(\.entry.id)), "a manual or unknown one")
            XCTAssertTrue(result.isDisjoint(with: automatic.prefix(100)), "one of the newest 100")
            XCTAssertTrue(result.isDisjoint(with: spared))
            if automatic.count <= 100 { XCTAssertEqual(result, []) }
            XCTAssertEqual(result, Set(automatic.dropFirst(100)).subtracting(spared + [original]), "and all others go")
            for _ in 0..<3 {
                XCTAssertEqual(BackupRule.surplus(of: entries.shuffled(using: &dice), original: original, sparing: spared), result, "any order")
            }
            if result.isEmpty { empty += 1 } else { full += 1 }
            if !spared.isDisjoint(with: automatic.dropFirst(100)) { sparedOne += 1 }
            if automatic.dropFirst(100).contains(original) { originalOne += 1 }
        }
        XCTAssertTrue(empty > 50 && full > 50 && sparedOne > 50 && originalOne > 20, "control: \(empty) \(full) \(sparedOne) \(originalOne)")
        XCTAssertEqual(BackupRule.automaticLimit, 100)
    }

    /// Exactly one reason is a person's. A new one fails to compile in `isAutomatic` and goes red here.
    func testWhichReasonsAreAutomatic() {
        XCTAssertEqual(BackupReason.allCases.filter { !$0.isAutomatic }, [.manual])
        XCTAssertEqual(BackupReason.allCases.count, 9)
        for reason in BackupReason.allCases {
            for (code, sentence) in [(reason.rawValue, nil), (nil, reason.text.vi), (reason.rawValue, reason.text.vi)] as [(String?, String?)] {
                let meta = BackupMeta(modelID: "", timestamp: "", toolVersion: "", reasonCode: code, reason: sentence, selfTestState: nil, files: [:])
                XCTAssertEqual([meta.isMadeByHand, meta.isAutomatic, meta.isOfSelfTest], [reason == .manual, reason != .manual, reason == .selfTestState])
            }
        }
    }

    // MARK: On disk

    /// From the first write on a Mac with a long history: exactly the old automatic ones are gone.
    func testAWriteCleansUpOldAutomaticBackupsAndNothingElse() throws {
        let original = try add(1000) // automatic itself, and the oldest
        let old = try (0..<7).map { try add(900 - $0) }
        let manual = [try add(950, .manual), try add(500, .manual)]
        let wordy = try add(940)
        try makeOld(wordy, "Sao lưu thủ công")
        let silent = try add(930)
        try makeOld(silent, nil)
        let kept = try (0..<98).map { try add(400 - $0, BackupReason.allCases.filter(\.isAutomatic)[$0 % 8], palette: $0 % 9 == 0) }
        let oldButKept = try add(420)
        try makeOld(oldButKept, "Trước khi chỉnh đèn")
        let before = ids
        try write()
        let new = ids.subtracting(before)
        XCTAssertEqual(new.count, 1)
        XCTAssertEqual(before.subtracting(ids), Set(old), "100 are left with the new one, and the original")
        XCTAssertEqual(ids, Set([original, wordy, silent, oldButKept] + manual + kept).union(new))
        for id in ids { XCTAssertNoThrow(try Backup.load(id: id, root: root)) }
    }

    /// What the owner's Mac holds on 2026-12-26, by number: 91, of which 88 are automatic.
    func testTheFirstDeletionOnAMacWith91Backups() throws {
        var made = [try add(2000, .manual, palette: true)]
        try makeOld(made[0], nil)
        for i in 1...90 {
            made.append(try add(2000 - i, i == 40 || i == 60 ? .manual : .beforeLighting))
            try makeOld(made[i], i == 40 || i == 60 ? "Sao lưu thủ công" : "Trước khi chỉnh đèn")
        }
        XCTAssertEqual(try controller().listBackups().original.id, made[0])
        for n in 1...12 {
            try write()
            XCTAssertEqual(ids.count, 91 + n, "nothing goes")
        }
        try write()
        XCTAssertEqual(Set(made).subtracting(ids), [made[1]], "the 13th: the oldest automatic one, and only that")
        try write()
        XCTAssertEqual(Set(made).subtracting(ids), [made[1], made[2]])
        XCTAssertEqual(ids.count, 103)
    }

    /// Everything below is as old as the one that goes, and says it is automatic.
    func testNothingUnusualIsEverDeleted() throws {
        let outside = try TemporaryFolder()
        let files = FileManager.default
        func damage(_ id: String, _ name: String, _ change: (inout Data) -> Void) throws {
            let url = root.appendingPathComponent(id).appendingPathComponent(name)
            var data = try Data(contentsOf: url)
            change(&data)
            try data.write(to: url)
        }
        try add(5000)
        try damage(add(990), "config.bin") { $0[70] ^= 1 } // well named, listed, and damaged
        try damage(add(989), "config.bin") { $0.removeLast() }
        try damage(add(988, palette: true), "palette.bin") { $0[3] ^= 1 }
        try files.removeItem(at: root.appendingPathComponent(add(987, palette: true)).appendingPathComponent("palette.bin"))
        try files.removeItem(at: root.appendingPathComponent(add(986)).appendingPathComponent("meta.json"))
        try files.removeItem(at: root.appendingPathComponent(add(985)).appendingPathComponent("config.bin"))
        try damage(add(984), "meta.json") { $0 = Data("{".utf8) }
        try edit(add(983), ["timestamp": "yesterday"])
        try edit(add(982), ["timestamp": "0"])
        try edit(add(981), ["modelID": "0x9B"])
        try Data("mine".utf8).write(to: root.appendingPathComponent(add(980)).appendingPathComponent("note.txt")) // sound, and something more
        try files.createDirectory(at: root.appendingPathComponent(add(979)).appendingPathComponent("more"), withIntermediateDirectories: true)
        try edit(add(978), ["files": ["config.bin": ["bytes": 128, "sha256": Hex.sha256(Fixture.real.bytes)], "../x": ["bytes": 1, "sha256": ""]]])
        let linked = root.appendingPathComponent(try add(977)).appendingPathComponent("config.bin") // a file that is a link
        try files.moveItem(at: linked, to: outside.url.appendingPathComponent("config.bin"))
        try files.createSymbolicLink(at: linked, withDestinationURL: outside.url.appendingPathComponent("config.bin"))
        let away = try add(976) // the whole folder is a link
        try files.moveItem(at: root.appendingPathComponent(away), to: outside.url.appendingPathComponent(away))
        try files.createSymbolicLink(at: root.appendingPathComponent(away), withDestinationURL: outside.url.appendingPathComponent(away))
        let renamed = try add(975) // a name no backup has
        try files.moveItem(at: root.appendingPathComponent(renamed), to: root.appendingPathComponent(renamed + " copy"))
        try Data("x".utf8).write(to: root.appendingPathComponent("20200101-000000"))
        try Data("x".utf8).write(to: root.appendingPathComponent(".DS_Store"))
        try files.createDirectory(at: root.appendingPathComponent("20200101-000001"), withIntermediateDirectories: true)
        for i in 0..<99 { try add(100 - i / 2) } // with the new one: 100
        // Beside the folder, too, whatever it looks like.
        try files.copyItem(at: root.appendingPathComponent(XCTUnwrap(ids.min())), to: folder.url.appendingPathComponent("20200101-000002"))

        let before = (try tree(folder.url), try tree(outside.url))
        let plain = try add(974)
        try write()
        XCTAssertFalse(ids.contains(plain), "control: an ordinary one of that age goes")
        let after = (try tree(folder.url), try tree(outside.url))
        XCTAssertEqual(after.0.merging(before.0) { $1 }, after.0, "nothing is gone, nothing has changed")
        XCTAssertEqual(before.0.filter { after.0[$0.key] == nil }, [:])
        XCTAssertEqual(after.1, before.1)
    }

    func testALinkInPlaceOfTheFolderIsNotFollowed() throws {
        let outside = try TemporaryFolder()
        for i in 0..<105 { try add(500 - i) }
        let real = outside.url.appendingPathComponent("elsewhere")
        try FileManager.default.moveItem(at: root, to: real)
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: real)
        try write()
        XCTAssertEqual(ids.count, 106)
        try FileManager.default.removeItem(at: root) // the link
        try FileManager.default.moveItem(at: real, to: root)
        try write()
        XCTAssertEqual(ids.count, 101, "control")
    }

    /// The folder can be written to, and what is in it opened by name, but not listed.
    func testAListingThatFailsDeletesNothing() throws {
        for i in 0..<105 { try add(500 - i) }
        keyboard.onTransfer = { [unowned self] in if keyboard.transferCount == 4 { try? setMode(0o300, root) } }
        try write()
        XCTAssertThrowsError(try Backup.entries(root: root), "control: it does fail")
        try setMode(0o700, root)
        XCTAssertEqual(ids.count, 106)
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.path), "nor is anything called the original")
        try write()
        XCTAssertEqual(ids.count, 101, "control")
    }

    /// A folder somebody chose is theirs.
    func testAFolderTheUserChoseIsNeverCleaned() throws {
        for i in 0..<105 { try add(500 - i) }
        let harness = try Harness()
        harness.keyboard = MockKeyboard()
        harness.devices = [.wired]
        let before = try tree(root)
        for _ in 0..<3 { XCTAssertEqual(harness.run("probe", "--backup-dir", root.path), 0) }
        XCTAssertEqual(harness.run("keyboard-set", "--sleep", "3"), 0)
        XCTAssertEqual(try tree(root).filter { before[$0.key] != nil }, before)
        XCTAssertEqual(ids.count, 108)
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.path))
    }

    // MARK: When

    /// Of every command and every method there is, those that write clean up, and the others do not.
    /// At no transfer is a backup missing, however the write goes.
    func testBackupsAreDeletedOnlyAfterTheLastTransferOfAWrite() throws {
        let old = try (0..<105).map { try add(5000 - $0) }
        let faults: [(name: String, prepare: (MockKeyboard) -> Void)] = [
            ("none", { _ in }), ("ignored", { $0.ignoresWrites = true }), ("damaged once", { $0.writesToCorrupt = 1 }),
            ("damaged", { $0.writesToCorrupt = .max }), ("unread", { $0.readFailuresAfterWrite = 1 }),
        ] + [5, 6, 8, 9, 11].map { n in ("unplugged at \(n)", { $0.unpluggedFromTransfer = $0.transferCount + n }) }
        var writers: Set<String> = []
        var failed = 0
        for command in DeviceLockTests.everyCommand {
            let arguments = DeviceLockTests.arguments(command)
            for fault in faults {
                let (harness, keyboard) = try DeviceLockTests.preparedHarness()
                let backups = Backup.root(in: harness.directory)
                for id in old { try FileManager.default.copyItem(at: root.appendingPathComponent(id), to: backups.appendingPathComponent(id)) }
                func names() throws -> Set<String> { Set(try FileManager.default.contentsOfDirectory(atPath: backups.path)) }
                let before = try names()
                // So that every write has something to change.
                keyboard.config[26] = 0
                keyboard.palette = Fixture.realPalette([PaletteLayout.slotOffsets(effect: 5, slot: 3).lowerBound: 9, 120: 9])
                fault.prepare(keyboard)
                var seen = before
                keyboard.onTransfer = {
                    let now = (try? names()) ?? []
                    XCTAssertTrue(now.isSuperset(of: seen), "\(arguments), \(fault.name): deleted before transfer \(keyboard.transferCount)")
                    seen = now
                }
                if harness.run(arguments) != 0 { failed += 1 }
                let hasWritten = !keyboard.writes.isEmpty || !keyboard.paletteWrites.isEmpty
                // The oldest is the original, so 4 + those made now, but not `saved`, which is a manual one.
                let automatic = Backup.list(root: backups).filter(\.meta.isAutomatic).count
                if hasWritten {
                    writers.insert(arguments.prefix(2).joined(separator: " "))
                    XCTAssertEqual(automatic, 101, "\(arguments), \(fault.name)")
                } else {
                    XCTAssertTrue(try names().isSuperset(of: before), "\(arguments), \(fault.name): no write, no deletion")
                    if fault.name == "none" { break } // it never writes
                }
            }
        }
        XCTAssertEqual(writers, [
            "selftest-write", "set --effect", "restore saved", "keyboard-set --sleep", "keyboard-set --knob", "palette-set --effect",
            "palette-restore saved", "api setLighting", "api setSleepTimer", "api setKnobMode", "api setPaletteColour",
            "api resetPaletteColour", "api restorePalette", "api restoreBackup",
        ])
        XCTAssertGreaterThan(failed, 50, "control: writes that went wrong")
    }

    /// Cleaning up in every state it can be in, trouble included, changes nothing the user is told.
    func testTroubleWithCleaningUpDoesNotTouchTheOutcome() throws {
        let troubles: [(name: String, deletes: Bool, prepare: (BackupKeeperTests) throws -> Void)] = [
            ("nothing to do", false, { _ in }),
            ("deletes", true, { for i in 0..<105 { try $0.add(500 - i) } }),
            ("the old ones cannot be deleted", false, { test in
                for i in 0..<105 { try test.setMode(0o500, test.root.appendingPathComponent(test.add(500 - i))) }
            }),
            ("the original cannot be noted", false, { test in
                for i in 0..<105 { try test.add(500 - i) }
                test.keyboard.onTransfer = { [unowned test] in try? test.setMode(0o500, test.folder.url) }
            }),
            ("the original is missing", false, { test in
                for i in 0..<105 { try test.add(500 - i) }
                try Data(#"{"id":"gone","createdAt":"","metaSHA256":""}"#.utf8).write(to: test.note)
            }),
        ]
        for faulty in [false, true] {
            var outcomes: Set<String> = []
            for trouble in troubles {
                try start()
                keyboard.ignoresWrites = faulty
                try trouble.prepare(self)
                let count = ids.count
                let outcome: String
                do { outcome = try controller().setSleepTimer(value: 7).rawHex } catch {
                    guard case Hi75Error.writeVerificationFailed(let failure) = error else { return XCTFail("\(error)") }
                    XCTAssertNoThrow(try Backup.load(id: failure.backupID, root: root), trouble.name)
                    outcome = error.vi
                }
                outcomes.insert(outcome)
                try setMode(0o700, folder.url)
                XCTAssertEqual(ids.count, trouble.deletes ? 101 : count + 1, trouble.name)
                for id in ids { try setMode(0o700, root.appendingPathComponent(id)) }
            }
            XCTAssertEqual(outcomes.count, 1, "the same whatever becomes of the old ones: \(outcomes)")
            XCTAssertEqual(outcomes.first?.contains(Storage.fileStamp(Fixture.date)), faulty, "control: a failure names its backup")
        }
    }

    /// The clock was set back, so that the backup of this very write looks older than 100 others.
    func testTheBackupOfTheWriteItselfStaysWhateverTheClockSays() throws {
        let original = try add(200_000)
        for i in 0..<100 { try add(500 - i) }
        date = ago(100_000)
        keyboard.ignoresWrites = true
        do {
            _ = try controller().setSleepTimer(value: 7)
            XCTFail("the write was ignored")
        } catch Hi75Error.writeVerificationFailed(let failure) {
            XCTAssertTrue(failure.backupID.hasPrefix(Storage.fileStamp(date)))
            XCTAssertNoThrow(try Backup.load(id: failure.backupID, root: root))
        }
        XCTAssertEqual(ids.count, 102)
        XCTAssertTrue(ids.contains(original))
        keyboard.ignoresWrites = false
        date = Fixture.date
        try write()
        XCTAssertEqual(ids.count, 101, "control: the next write is not about that one")
    }

    /// Making a backup, and failing at it, is no write.
    func testWithoutAWriteNothingIsDeleted() throws {
        for i in 0..<105 { try add(500 - i) }
        let keeper = BackupKeeper(supportDirectory: folder.url, isCheck: false)
        _ = try keeper.cleaningUp { keyboard }
        _ = try keeper.cleaningUp { // as when the disk is full
            try FileManager.default.createDirectory(at: root.appendingPathComponent("half"), withIntermediateDirectories: true)
        }
        _ = try controller().setKnobMode(value: Int(keyboard.config[26])) // unchanged
        _ = try controller().backUpNow()
        XCTAssertEqual(ids.count, 106)
        try keeper.cleaningUp { _ = try add(0) }
        XCTAssertEqual(ids.count, 102, "control: 100, the original and the manual one")
    }

    /// `--smoke` can ask for three methods only; this holds for whatever else it might reach.
    func testACheckLeavesNoTrace() throws {
        for i in 0..<105 { try add(500 - i) }
        let before = try tree(root)
        let list = try controller(isCheck: true).listBackups()
        XCTAssertEqual(list.original, try controller(isCheck: true).listBackups().original)
        XCTAssertEqual(list.original.state, .saved, "it is shown all the same")
        _ = try controller(isCheck: true).status()
        _ = try controller(isCheck: true).readState()
        XCTAssertEqual(try tree(root), before)
        _ = try controller(isCheck: true).setSleepTimer(value: 7)
        _ = try controller(isCheck: true).backUpNow()
        XCTAssertEqual(try tree(root).filter { before[$0.key] != nil }, before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.path))
        _ = try controller().listBackups()
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path), "control")
    }

    /// Deleting changes the date of the folder, by which a palette written elsewhere is noticed.
    func testCleaningUpIsNoReasonToReadThePaletteAgain() throws {
        for i in 0..<105 { try add(500 - i) }
        let controller = controller()
        _ = try controller.readState()
        _ = try controller.setSleepTimer(value: 7)
        XCTAssertEqual(ids.count, 101, "control")
        _ = try controller.readState()
        XCTAssertEqual(keyboard.calls.filter { $0 == .read(.palette) }.count, 1)
    }

    // MARK: The original

    private func original() throws -> OriginalBackupReply { try controller().listBackups().original }

    /// Every way in which the first backup of a new user can come about.
    func testTheFirstBackupBecomesTheOriginalAndStaysIt() throws {
        let ways: [(String, (Controller) throws -> Void)] = [
            ("a write", { _ = try $0.setSleepTimer(value: 7) }), ("a colour", { _ = try $0.setPaletteColour(effectId: 1, slot: 0, rgb: "010203") }),
            ("the button", { _ = try $0.backUpNow() }),
        ]
        for (name, make) in ways {
            try start()
            XCTAssertEqual(try original().state, .none)
            XCTAssertFalse(FileManager.default.fileExists(atPath: note.path), "nothing to note yet")
            try make(controller())
            let first = try XCTUnwrap(Backup.list(root: root).last)
            XCTAssertEqual(first.config, Fixture.real.block, name)
            let written = try Data(contentsOf: note)
            XCTAssertEqual(try JSONDecoder().decode(OriginalBackup.Note.self, from: written).id, first.id, name)

            // Older ones that turn up later, more writes, more launches.
            try add(9000)
            try add(9001, .manual)
            for i in 0..<105 { try add(500 - i) }
            for _ in 0..<3 { try write() }
            let reply = try original()
            XCTAssertEqual([reply.state.rawValue, reply.id, reply.createdAt], ["saved", first.id, first.meta.timestamp], name)
            XCTAssertEqual(try Data(contentsOf: note), written, "never written again")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).filter { $0.hasSuffix(".tmp") }, [])
        }
    }

    /// The oldest that is sound and holds what the user had.
    func testWhichOldBackupIsTheOriginal() throws {
        try add(900, .selfTestState)
        let sentence = try add(899)
        try makeOld(sentence, "Tự kiểm tra ghi: trạng thái thử, không cần khôi phục")
        try edit(sentence, ["selfTestState": nil])
        let damaged = root.appendingPathComponent(try add(898)).appendingPathComponent("config.bin")
        try Data(Fixture.real([70: 1]).bytes).write(to: damaged)
        try edit(add(897), ["modelID": "0x9B"])
        let right = try add(896, .manual)
        try makeOld(right, nil)
        try add(895)
        XCTAssertEqual(try original().id, right)
    }

    /// Whatever has happened to it, it is said, nothing takes its place and nothing is deleted.
    func testAnOriginalThatIsGoneOrDamagedIsReportedAndNotReplaced() throws {
        let files = FileManager.default
        let ways: [(String, OriginalBackupReply.State, (URL) throws -> Void)] = [
            ("gone", .missing, { try files.removeItem(at: $0) }),
            ("a link", .missing, { try files.moveItem(at: $0, to: self.folder.url.appendingPathComponent("x"))
                try files.createSymbolicLink(at: $0, withDestinationURL: self.folder.url.appendingPathComponent("x")) }),
            ("no meta.json", .damaged, { try files.removeItem(at: $0.appendingPathComponent("meta.json")) }),
            ("other bytes", .damaged, { try Data(Fixture.real([70: 1]).bytes).write(to: $0.appendingPathComponent("config.bin")) }),
            ("no palette", .damaged, { try files.removeItem(at: $0.appendingPathComponent("palette.bin")) }),
            // Sound in itself, but not the same any more.
            ("another backup under its name", .damaged, { try self.edit($0.lastPathComponent, ["timestamp": "2026-01-01T00:00:00Z"]) }),
            ("an unreadable note", .damaged, { _ in try Data("{".utf8).write(to: self.note) }),
            ("a note that leads elsewhere", .damaged, { _ in
                try Data(#"{"id":"../backups","createdAt":"","metaSHA256":""}"#.utf8).write(to: self.note) }),
        ]
        for (name, state, harm) in ways {
            try start()
            let first = try add(900, palette: true)
            for i in 0..<105 { try add(500 - i) }
            XCTAssertEqual(try original().id, first)
            try harm(root.appendingPathComponent(first))
            let (noted, before) = (try Data(contentsOf: note), try tree(root))
            for _ in 0..<2 {
                try write()
                XCTAssertEqual(try original().state, state, name)
            }
            XCTAssertEqual(try tree(root).filter { before[$0.key] != nil }, before, "\(name): nothing is deleted")
            XCTAssertEqual(try Data(contentsOf: note), noted, "\(name): nothing is noted instead")

            let harness = try Harness()
            for (language, words) in [(Language.vi, "Không bản nào được lấy thay"), (.en, "No other backup takes its place")] {
                harness.language = language
                try? files.removeItem(at: harness.directory)
                try files.copyItem(at: folder.url, to: harness.directory)
                harness.output = []
                XCTAssertEqual(harness.run("backups"), 0)
                XCTAssertTrue(try XCTUnwrap(harness.output.last).contains(words), harness.output.last ?? "")
                XCTAssertFalse(harness.text.contains("[original]") && state == .missing)
            }
        }
        // It is the same one again once it is back.
        try start()
        let first = root.appendingPathComponent(try add(900))
        try add(800)
        _ = try original()
        let aside = folder.url.appendingPathComponent("aside")
        try files.moveItem(at: first, to: aside)
        XCTAssertEqual(try original().state, .missing)
        try files.moveItem(at: aside, to: first)
        XCTAssertEqual(try original().state, .saved)
    }

    func testTheCommandLineMarksTheOriginal() throws {
        let harness = try Harness()
        for i in 0..<3 {
            _ = try Backup.write(
                modelID: 0xA3, config: Fixture.real.block, palette: nil, label: BackupLabel(reason: .beforeLighting),
                root: Backup.root(in: harness.directory), date: ago(i))
        }
        for (language, mark) in [(Language.vi, "[bản gốc]"), (.en, "[original]")] {
            harness.language = language
            harness.output = []
            XCTAssertEqual(harness.run("backups"), 0)
            XCTAssertEqual(harness.output.map { $0.hasSuffix("  " + mark) }, [false, false, true])
            harness.output = []
            XCTAssertEqual(harness.run("--help"), 0)
            XCTAssertTrue(harness.text.contains("100"))
        }
    }
}
