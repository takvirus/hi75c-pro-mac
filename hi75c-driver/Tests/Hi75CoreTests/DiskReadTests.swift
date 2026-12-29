import Synchronization
import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// What the page asks every 2 s must not read the disk again while nothing there has changed.
final class DiskReadTests: XCTestCase {
    private struct Reads: Equatable, CustomStringConvertible {
        var files = 0
        var folders = 0
        var stamps = 0
        var description: String { "\(files) files, \(folders) listings, \(stamps) stamps" }
    }

    private var folder: TemporaryFolder!
    private var devices: [USBDeviceID] = [.wired]
    private var root: URL { Backup.root(in: folder.url) }

    override func setUpWithError() throws { folder = try TemporaryFolder() }
    override func tearDown() { Disk.observer = nil }

    /// Everything read below `folder` while `work` runs, on any thread.
    private func reads(in folder: URL? = nil, _ work: () throws -> Void) rethrows -> Reads {
        let path = (folder ?? self.folder.url).path + "/"
        let counter = Counter()
        Disk.observer = { look, url in
            guard (url.path + "/").hasPrefix(path) else { return }
            counter.reads.withLock {
                switch look {
                case .file: $0.files += 1
                case .folder: $0.folders += 1
                case .stamp: $0.stamps += 1
                }
            }
        }
        defer { Disk.observer = nil }
        try work()
        return counter.reads.withLock { $0 }
    }
    private final class Counter: Sendable { let reads = Mutex(Reads()) }

    private func controller() -> Controller {
        let keyboard = MockKeyboard()
        return Controller(
            openTransport: { keyboard }, listDevices: { [unowned self] in devices }, supportDirectory: folder.url,
            now: { Fixture.date }, sleep: { _ in })
    }

    private func add(_ count: Int, to root: URL, from first: Int = 1) throws {
        for n in first..<first + count {
            _ = try Backup.write(
                modelID: 0xA3, config: Fixture.real.block, palette: Fixture.realPalette, label: BackupLabel(reason: .manual), root: root,
                date: Fixture.date.addingTimeInterval(Double(n)))
        }
    }

    /// 100 backups, a calibration and an original palette: a folder in use.
    private func fill(_ url: URL, _ count: Int = 100) throws {
        try add(count, to: Backup.root(in: url))
        try CalibrationStore(url: url.appendingPathComponent("calibration.json")).save(Fixture.calibration())
        try OriginalPalette.keep(Fixture.validatedPalette(), in: url)
    }

    // MARK: The polled methods

    /// First call, then 29 more with nothing changing.
    private func poll(_ name: String, in folder: URL? = nil, _ call: () throws -> Void) rethrows -> (first: Reads, rest: Reads) {
        let first = try reads(in: folder, call)
        let rest = try reads(in: folder) { for _ in 2...30 { try call() } }
        print("disk, \(name): first call \(first); the next 29 \(rest)")
        return (first, rest)
    }

    func testAPollReadsNoFileAgain() throws {
        try fill(folder.url)
        for (name, connected) in [("with the cable", [USBDeviceID.wired]), ("no keyboard", [])] {
            devices = connected
            let controller = controller()
            let status = try poll("status, \(name)") { XCTAssertEqual(try controller.status().backups, 100) }
            // meta.json and config.bin of each, the calibration and the original palette.
            XCTAssertEqual(status.first, Reads(files: 202, folders: 1, stamps: 3))
            XCTAssertEqual(status.rest, Reads(files: 0, folders: 0, stamps: 87))
        }
        devices = [.wired]
        let controller = controller()
        let state = try poll("readState") { XCTAssertNotNil(try controller.readState().slots) }
        XCTAssertEqual(state.first.files, 1)
        XCTAssertEqual(state.rest, Reads(files: 0, folders: 0, stamps: 29))
        let snapshot = try poll("snapshot") { _ = try controller.snapshot() }
        XCTAssertEqual([snapshot.first, snapshot.rest], [Reads(), Reads()])

        // Control: the counter, on what `status` did before.
        let before = reads { for _ in 1...30 { XCTAssertEqual(Backup.list(root: root).count, 100) } }
        print("disk, control, 30 times Backup.list: \(before)")
        XCTAssertEqual(before, Reads(files: 6000, folders: 30, stamps: 0))
    }

    /// The states in which `labState` looks at the backups: a whole read over the receiver to compare, and
    /// a block over Bluetooth that could be written.
    func testAPollOverTheAirReadsNoFileAgain() throws {
        let receiver = try ReceiverBench()
        try fill(receiver.folder.url, 99)
        receiver.pass(8)
        XCTAssertNotNil(receiver.monitor.labState().backup, "control: there is something to compare")
        let fresh = ReceiverDesk(directory: receiver.folder.url, setting: ExperimentsSetting(store: receiver.store))
        let block = Fixture.real([14: 1]).bytes
        let compared = poll("newest backup to compare with", in: receiver.folder.url) { XCTAssertNotNil(fresh.editing.differencesFromNewestBackup(block)) }
        XCTAssertGreaterThan(compared.first.files, 200, "control")
        XCTAssertEqual(compared.rest.files + compared.rest.folders, 0)

        let bluetooth = try BluetoothBench()
        try fill(bluetooth.folder.url, 99)
        try bluetooth.gather()
        for (name, monitor, url) in [("receiver", receiver.monitor, receiver.folder.url), ("Bluetooth", bluetooth.monitor, bluetooth.folder.url)] {
            let lab = poll("labState, \(name)", in: url) { _ = monitor.labState() }
            XCTAssertEqual(lab.rest.files + lab.rest.folders, 0, name)
            XCTAssertGreaterThan(lab.rest.stamps, 0, "control: it does look at the backups")
            let state = poll("wirelessState, \(name)", in: url) { _ = monitor.snapshot() }
            XCTAssertEqual([state.first, state.rest], [Reads(), Reads()], name)
        }
        XCTAssertEqual(bluetooth.state.steps[0].isEnabled, true, "control: the way back was asked for")
        // What decides about a write is read each time.
        for _ in 1...2 { XCTAssertGreaterThan(reads(in: bluetooth.folder.url) { XCTAssertTrue(bluetooth.desk.bluetooth.hasWayBack()) }.files, 200) }
    }

    /// Whatever a method reads goes through `Disk`, or the counts above say nothing.
    func testEveryFileIsReadThroughDisk() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let reading = try NSRegularExpression(
            pattern: #"\((?:contentsOf|contentsOfFile|contentsOfURL|forReadingFrom|forReadingAtPath|forUpdating): (?!Data|line)|\b(?:contentsOfDirectory|subpathsOfDirectory|subpaths|enumerator|contents)\(at|(?<![\w.]|func )(?:InputStream|fopen|open|openat|opendir|fread|readdir|mmap)\("#)
        var found: [String] = []
        for module in ["Hi75Core", "Hi75AppSupport"] {
            for path in try FileManager.default.subpathsOfDirectory(atPath: sources.appendingPathComponent(module).path).sorted() where path.hasSuffix(".swift") {
                for line in try String(contentsOf: sources.appendingPathComponent(module).appendingPathComponent(path), encoding: .utf8).split(separator: "\n") {
                    let text = line.trimmingCharacters(in: .whitespaces)
                    guard !text.hasPrefix("//"), reading.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil else { continue }
                    found.append("\(path): \(text)")
                }
            }
        }
        let known = [
            "Disk.swift: return try Data(contentsOf: url)", "Disk.swift: return try FileManager.default.contentsOfDirectory(atPath: folder.path)",
            "DeviceLock.swift: let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)", // must be opened each time
            "InstanceLock.swift: let descriptor = open(directory.appendingPathComponent(\"app.lock\").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)", // at the start
            "ResourceStore.swift: guard let file = file(for: url), let body = try? Data(contentsOf: file.url) else {", // the page itself
            "WirelessLog.swift: var kept = (try? Data(contentsOf: url)) ?? Data()", // when a line is added
        ]
        XCTAssertEqual(found.filter { !known.contains($0) }, [])
        XCTAssertEqual(known.filter { !found.contains($0) }, [], "control: the scan finds the known ones")
    }

    // MARK: What must be seen

    func testAChangedFolderIsSeenAtTheNextCall() throws {
        try fill(folder.url, 5)
        let controller = controller()
        func count() throws -> Int { try controller.status().backups }
        func check(_ expected: Int, _ what: String) throws {
            XCTAssertEqual(try count(), expected, what)
            XCTAssertEqual(Backup.list(root: root).count, expected, "control: \(what)")
        }
        try check(5, "at first")
        let files = FileManager.default
        // By somebody else: nothing here tells `Backup.generation`.
        let ids = Backup.list(root: root).map(\.id)
        let other = root.appendingPathComponent("copied")
        try files.copyItem(at: root.appendingPathComponent(ids[0]), to: other)
        try check(6, "added")
        try files.removeItem(at: other)
        try check(5, "deleted")
        try files.moveItem(at: root.appendingPathComponent(ids[1]), to: folder.url.appendingPathComponent("away"))
        try check(4, "moved away")
        try files.moveItem(at: folder.url.appendingPathComponent("away"), to: root.appendingPathComponent(ids[1]))
        try check(5, "and back")
        // One gone and one come between two calls, and the modification time set back.
        var before = stat(), after = stat()
        XCTAssertEqual(stat(root.path, &before), 0)
        try files.removeItem(at: root.appendingPathComponent(ids[2]))
        try files.createDirectory(at: root.appendingPathComponent("empty"), withIntermediateDirectories: false)
        XCTAssertEqual(utimensat(AT_FDCWD, root.path, [before.st_atimespec, before.st_mtimespec], 0), 0)
        XCTAssertEqual(stat(root.path, &after), 0)
        XCTAssertEqual([before.st_mtimespec.tv_sec, before.st_mtimespec.tv_nsec], [after.st_mtimespec.tv_sec, after.st_mtimespec.tv_nsec], "control")
        try check(4, "replaced by an incomplete one")

        // Being written: the folder of the backup is there first, and its last file comes later.
        for name in ["config.bin", "meta.json"] {
            try files.copyItem(at: root.appendingPathComponent(ids[0]).appendingPathComponent(name), to: root.appendingPathComponent("empty").appendingPathComponent(name))
            try check(name == "meta.json" ? 5 : 4, name)
        }
        // A damaged one is repaired in place.
        let meta = root.appendingPathComponent("empty/meta.json"), good = try Data(contentsOf: meta)
        try files.removeItem(at: root.appendingPathComponent(ids[3]))
        try Data("{".utf8).write(to: meta)
        try check(3, "damaged, and the folder changed")
        try good.write(to: meta)
        try check(4, "repaired")

        // The known edge: damaged in place, it counts until the folder changes, and cannot be restored.
        try Data("{".utf8).write(to: meta)
        XCTAssertEqual(try count(), 4)
        XCTAssertEqual(try controller.listBackups().backups.count, 3)
        XCTAssertThrowsError(try controller.restoreBackup(id: "empty"))
        try files.createDirectory(at: root.appendingPathComponent("another"), withIntermediateDirectories: false)
        try check(3, "seen with the next change")

        try files.removeItem(at: root)
        try check(0, "no folder")
        try add(1, to: root)
        try check(1, "a new one")
    }

    /// Even if the folder said nothing of it.
    func testWhatThisProcessDoesIsSeenWithoutTheFolder() throws {
        try fill(folder.url, 1)
        let stamp = FileStamp(device: 0, inode: 0, links: 0, size: 0, changed: [])
        let look = BackupLook(supportDirectory: folder.url, stamp: { _ in stamp })
        XCTAssertEqual(look.count, 1)
        try FileManager.default.copyItem(at: root.appendingPathComponent(Backup.list(root: root)[0].id), to: root.appendingPathComponent("copied"))
        XCTAssertEqual(look.count, 1, "control: a folder that says nothing")
        try add(1, to: root, from: 2)
        XCTAssertEqual(look.count, 3, "written")

        // The clean-up: more automatic ones than are kept.
        for n in 3...103 {
            _ = try Backup.write(
                modelID: 0xA3, config: Fixture.real.block, palette: nil, label: BackupLabel(reason: .beforeLighting), root: root,
                date: Fixture.date.addingTimeInterval(Double(n)))
        }
        XCTAssertEqual(look.count, 104)
        var seenInside = 0
        try BackupKeeper(supportDirectory: folder.url, isCheck: false).cleaningUp {
            _ = try Backup.write(
                modelID: 0xA3, config: Fixture.real.block, palette: nil, label: BackupLabel(reason: .beforeLighting), root: root,
                date: Fixture.date.addingTimeInterval(200))
            seenInside = look.count
        }
        XCTAssertEqual(seenInside, 105)
        XCTAssertEqual(look.count, Backup.list(root: root).count, "deleted")
        XCTAssertLessThan(look.count, 105)
    }

    /// The button, a write and a restore, as the page starts them.
    func testTheCountFollowsWhatTheControllerDoes() throws {
        try fill(folder.url, 2)
        let controller = controller()
        XCTAssertEqual(try controller.status().backups, 2)
        let made = try controller.backUpNow()
        XCTAssertEqual(try controller.status().backups, 3)
        _ = try controller.setLighting(brightness: 1)
        XCTAssertEqual(try controller.status().backups, 4)
        _ = try controller.restoreBackup(id: made.id)
        XCTAssertEqual(try controller.status().backups, 5)
        XCTAssertEqual(Backup.list(root: root).count, 5, "control")
    }

    /// The two files `status` shows something of. Unlike a backup, one changed in place is seen as well.
    func testAChangedFileIsSeenAtTheNextCall() throws {
        let controller = controller(), files = FileManager.default
        let calibration = folder.url.appendingPathComponent("calibration.json"), palette = OriginalPalette.url(in: folder.url)
        func check(_ isCalibrated: Bool, _ state: OriginalPaletteState, _ what: String) throws {
            for _ in 1...2 {
                let status = try controller.status()
                XCTAssertEqual(status.calibration != nil, isCalibrated, what)
                XCTAssertEqual(status.originalPalette, state, what)
                XCTAssertEqual(try controller.readState().slots != nil, isCalibrated, what)
            }
        }
        try check(false, .none, "nothing there")
        try fill(folder.url, 1)
        try check(true, .saved, "saved")
        let good = try (Data(contentsOf: calibration), Data(contentsOf: palette))
        for (url, data) in [(calibration, good.0), (palette, good.1)] { try Data(repeating: 0, count: data.count).write(to: url) } // the same size, in place
        try check(false, .damaged, "damaged")
        try good.0.write(to: calibration)
        try good.1.write(to: palette, options: .atomic)
        try check(true, .saved, "repaired")
        for url in [calibration, palette] { try files.removeItem(at: url) }
        try check(false, .none, "deleted")
    }
}
