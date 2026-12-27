import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// Reading and writing over the 2.4G receiver, against `FakeReceiver`. No test here can reach a device.
final class ReceiverTests: XCTestCase {
    private let effect10 = ReceiverJob.lighting(.init(effectId: 10, brightness: 3, speed: 1, color: 5))
    /// What `effect10` makes of `Fixture.real`: effect, brightness, speed and colour, nothing else.
    private let intended10 = Fixture.real([10: 10, 76: 3, 77: 0x15]).bytes

    private func golden(_ index: Int, _ block: [UInt8]) -> [UInt8] {
        WirelessFixture.packet(0x04, count: 10, index: UInt8(index), Array(block[index * 14..<min(index * 14 + 14, 128)]))
    }

    private func whole(_ block: [UInt8]) -> [[UInt8]] { (0..<10).map { golden($0, block) } }

    // MARK: Which link

    func testPresenceIsTheCableThenBluetoothThenTheReceiver() {
        for (wired, bluetooth, receiver, expected) in [
            (true, true, true, WirelessPresence.wired), (true, true, false, .wired), (true, false, true, .wired), (true, false, false, .wired),
            (false, true, true, .bluetooth), (false, true, false, .bluetooth), (false, false, true, .receiver), (false, false, false, .absent),
        ] { XCTAssertEqual(WirelessPresence(isWired: wired, isBluetooth: bluetooth, isReceiver: receiver), expected) }
    }

    /// The reports of the receiver's vendor interface, as its descriptor lists them: 13 in and out, keys
    /// in 04, and 03, 05, 07 and the feature 06.
    static let receiverDescriptor = """
        0602FF0902A1018513150026FF00750895130902810009029100C0
        05010906A101850405071900299F1500250175019 5A08102C0
        05010980A10185031981298315002501750195038102750195058101C0
        050C0901A10185051500268003190 02A8003751095018100C0
        05010902A1018507050919012905150025017501950581027503950181010501093009311601 8026FF7F7510950281060938158 1257F750895018106050C0A380275089501 8106C0
        0604FF0901A10185061500 26FF00750895070901B102C0
        """

    /// Those bytes with what the I/O registry says besides.
    private func receiverProperties(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> [String: Any] {
        func element(_ type: Int, _ id: Int, _ page: Int) -> [String: Any] { ["Type": type, "ReportID": id, "UsagePage": page] }
        var result: [String: Any] = [
            "Product": "2.4G Wireless Receiver", "Transport": "USB", "VendorID": 0x3554, "ProductID": 0xFA09, "PrimaryUsagePage": 0xFF02,
            "PrimaryUsage": 2, "MaxInputReportSize": 21, "MaxOutputReportSize": 20,
            "ReportDescriptor": Data(try XCTUnwrap(Hex.parse(Self.receiverDescriptor.filter { !$0.isWhitespace }))),
            "Elements": [["Type": 513, "ReportID": 0, "UsagePage": 1, "Elements": [
                element(1, 0x13, 0xFF02), element(129, 0x13, 0xFF02), element(2, 4, 7), element(2, 3, 1), element(3, 5, 0x0C),
                element(2, 7, 9), element(1, 7, 1), element(1, 7, 0x0C), element(257, 6, 0xFF04),
            ]] as [String: Any]],
        ]
        change(&result)
        return result
    }

    /// PRIVACY: of the receiver, too, the vendor's report is all that is looked at.
    func testOfTheReceiverOnlyTheVendorReportIsLookedAt() throws {
        let info = WirelessDeviceInfo(properties: try receiverProperties())
        let fields = try XCTUnwrap(info.fields)
        var sizes: [String: Int] = [:]
        for field in fields { sizes["\(field.kind.rawValue) \(field.reportID)", default: 0] += field.bits }
        XCTAssertEqual(sizes, [
            "input 19": 152, "output 19": 152, "input 4": 160, "input 3": 8, "input 5": 16, "input 7": 56, "feature 6": 56,
        ], "control: shaped like the receiver")
        XCTAssertEqual(info.loggable, [0x13])
        XCTAssertTrue(info.isReadable)
        for id in UInt8.min...UInt8.max {
            let report = [id] + [UInt8](repeating: 0x55, count: 20)
            XCTAssertEqual(VendorReportFilter.bytesToKeep(of: report, id: UInt32(id), loggable: info.loggable), id == 0x13 ? report : nil, "\(id)")
        }
        // The other interface, a boot keyboard: nothing to read there, and so never opened.
        let plain = WirelessDeviceInfo(properties: try receiverProperties {
            $0["ReportDescriptor"] = Data(Hex.parse("05010906A101050719E029E71500250175019508810295017508810195067508150025650507190029658100C0")!)
            $0["Elements"] = [["Type": 2, "ReportID": 0, "UsagePage": 7]]
        })
        XCTAssertNotNil(plain.fields, "control: it is understood")
        XCTAssertEqual(plain.loggable, [])
        XCTAssertFalse(plain.isReadable)
        XCTAssertFalse(WirelessTarget.mayOpen(vendorID: 0x3554, productID: 0xFA09, isReadable: plain.isReadable, for: .liveReader))
        XCTAssertTrue(WirelessTarget.mayOpen(vendorID: 0x3554, productID: 0xFA09, isReadable: info.isReadable, for: .liveReader), "control")
    }

    // MARK: Reading

    func testAWholeReadTakesOneRequestAndIsShown() throws {
        let bench = try ReceiverBench(isOn: false)
        bench.tick()
        XCTAssertEqual(bench.world.requests.map(\.read), [.battery, .config])
        XCTAssertEqual([bench.world.opened, bench.world.closed, bench.world.bluetoothOpened], [1, 1, 0])
        let state = bench.monitor.snapshot()
        XCTAssertEqual([state.isSeen, state.isWriteOn, state.isWritable], [true, false, false])
        XCTAssertEqual(state.link, .receiver)
        XCTAssertEqual(state.battery?.percent, 100)
        XCTAssertEqual(state.config?.effectId, Int(Fixture.real[10]))
        let read = try XCTUnwrap(bench.monitor.labState().read)
        XCTAssertEqual(read.attempts, [Array(0..<10)])
        XCTAssertTrue(read.isComplete)
        let lines = bench.world.log.map(\.text)
        XCTAssertTrue(lines.contains("config block: " + Hex.compact(Fixture.real.bytes).uppercased()), "\(lines)")
        XCTAssertTrue(lines.contains { $0.hasPrefix("config attempt 1: packets 0 1 2 3 4 5 6 7 8 9, first after 15 ms") }, "\(lines)")
        XCTAssertEqual(bench.world.writes, [])
    }

    /// What got lost is asked for again, twice at most, half a second apart, and nothing is filled in.
    func testLostPacketsAreAskedForAgain() throws {
        let losses: [(name: String, lost: (Int, Int) -> Bool, attempts: [[Int]], isComplete: Bool)] = [
            ("once", { $0 == 1 && [2, 3].contains($1) }, [[0, 1, 4, 5, 6, 7, 8, 9], Array(0..<10)], true),
            ("half and half", { $0 % 2 == $1 % 2 }, [[0, 2, 4, 6, 8], [1, 3, 5, 7, 9]], true),
            ("always the same, as over Bluetooth", { [2, 3, 6, 7].contains($1) }, [[0, 1, 4, 5, 8, 9], [0, 1, 4, 5, 8, 9], [0, 1, 4, 5, 8, 9]], false),
        ]
        for (name, lost, attempts, isComplete) in losses {
            let bench = try ReceiverBench()
            bench.world.isLost = lost
            bench.tick()
            let state = bench.monitor.labState()
            XCTAssertEqual(state.read?.attempts, attempts, name)
            XCTAssertEqual(state.read?.isComplete, isComplete, name)
            XCTAssertEqual(bench.monitor.snapshot().isWritable, isComplete, name)
            XCTAssertEqual(bench.world.log.contains { if case .block = $0 { true } else { false } }, isComplete, name)
            let times = bench.world.requests.map(\.at)
            for (one, next) in zip(times, times.dropFirst()) { XCTAssertGreaterThanOrEqual(next - one, 0.5, name) }
        }
    }

    /// The next request waits for 350 ms of silence, however long the burst is.
    func testARequestWaitsForTheEndOfTheBurst() throws {
        final class Slow: WirelessChannel {
            let connectionID: UInt64? = 1
            var time: TimeInterval = 0
            var sent: [TimeInterval] = []
            var frames: [(TimeInterval, [UInt8])] = []
            func send(_ read: WirelessRead) -> Int32 {
                sent.append(time)
                // Nine packets 250 ms apart; the tenth is lost.
                if sent.count == 1 { frames = WirelessFixture.config(Array(0..<9)).enumerated().map { (0.25 * Double($0 + 1), $1) } }
                return 0
            }
            func nextReport(within seconds: TimeInterval) -> [UInt8]? {
                guard let next = frames.first, next.0 <= time + max(0, seconds) else { time += max(0, seconds); return nil }
                time = max(time, next.0)
                return frames.removeFirst().1
            }
        }
        let channel = Slow()
        let rest = WirelessRest(now: { channel.time }, isQuiet: { true }, isAnyKeyDown: { false })
        let read = ReceiverRead.take(from: channel, over: ReceiverConnection(id: nil), rest: rest, next: channel.nextReport, log: { _ in })
        XCTAssertEqual(channel.sent.count, 2)
        XCTAssertEqual(channel.sent.last ?? 0, 2.25 + 0.35, accuracy: 0.001)
        XCTAssertEqual(read.gap, .incomplete)
    }

    /// Whoever asks for the read: none goes out while keys are in use, neither the first nor a repeat.
    func testNoRequestGoesOutWhileKeysAreInUse() throws {
        for (requestsBeforeAKey, expected) in [(0, 0), (1, 1), (2, 2), (9, 3)] {
            let world = FakeReceiver()
            world.isLost = { $1 == 7 }
            let rest = WirelessRest(now: { world.time }, isQuiet: { world.configReads < requestsBeforeAKey }, isAnyKeyDown: { false })
            let read = try world.withReceiver { ReceiverRead.take(from: $0, over: ReceiverConnection(id: nil), rest: rest, next: $0.nextReport, log: { _ in }) }.get()
            XCTAssertEqual(world.configReads, expected)
            XCTAssertEqual(read.gap, expected == 0 ? .keysInUse : .incomplete)
        }
    }

    func testAContradictionADamagedPacketAnErrorOrABadEndSpoilARead() throws {
        let good = WirelessFixture.config(Array(0..<10))
        func read(_ frames: [[UInt8]]) -> ReceiverRead {
            final class Once: WirelessChannel {
                let connectionID: UInt64? = 1
                var time: TimeInterval = 0
                var frames: [[UInt8]] = []
                func send(_ read: WirelessRead) -> Int32 { 0 }
                func nextReport(within seconds: TimeInterval) -> [UInt8]? {
                    guard frames.isEmpty else { return frames.removeFirst() }
                    time += max(0, seconds)
                    return nil
                }
            }
            let channel = Once()
            channel.frames = frames
            return ReceiverRead.take(
                from: channel, over: ReceiverConnection(id: nil), rest: WirelessRest(now: { channel.time }, isQuiet: { true }, isAnyKeyDown: { false }), next: channel.nextReport, log: { _ in })
        }
        var damaged = good
        damaged[6][7] ^= 1
        let error = WirelessFixture.packet(0x44, count: 0x8A, index: 3, []), otherError = WirelessFixture.packet(0xC4, count: 10, index: 3, [])
        for (name, frames, gap) in [
            ("whole", good, nil), ("backwards, one twice", good.reversed() + [good[4]], nil), ("events in between", [WirelessFixture.push] + good, nil),
            ("contradiction", good + WirelessFixture.config([2], Fixture.real([30: 9]).bytes), .contradicted),
            ("damaged", damaged, .incomplete), ("nothing", [], .nothing), ("another command", [WirelessFixture.battery()], .nothing),
            ("error bit", good + [error], .error), ("error bit in the command", [otherError] + good, .error),
            ("no end mark", WirelessFixture.config(Array(0..<10), Array(Fixture.real.bytes.dropLast()) + [0]), .trailer),
        ] as [(String, [[UInt8]], ReceiverRead.Gap?)] {
            let read = read(frames)
            XCTAssertEqual(read.gap, gap, name)
            XCTAssertEqual(read.block?.bytes, gap == nil ? Fixture.real.bytes : nil, name)
        }
    }

    /// Asleep, off, or on another link: a state, not an error, and no storm of requests.
    func testAKeyboardThatDoesNotAnswerIsLeftAlone() throws {
        let bench = try ReceiverBench()
        bench.world.isAsleep = true
        bench.pass(600)
        XCTAssertEqual(bench.world.requests.map(\.read), [.battery, .config], "one try in ten minutes")
        let state = bench.monitor.snapshot()
        XCTAssertEqual([state.isSeen, state.isWritable], [true, false])
        XCTAssertEqual(state.lastRead, .noAnswer)
        XCTAssertEqual(bench.world.log.last, .asleep)
        // Typing on any keyboard is a reason to look again, five seconds apart at least.
        let from = bench.world.time
        for _ in 0..<150 { bench.world.lastKeyAt = bench.world.time; bench.pass(2) }
        XCTAssertLessThanOrEqual(bench.world.requests.count, 2 + 2 * Int((bench.world.time - from) / 5))
        bench.world.isAsleep = false
        bench.world.lastKeyAt = bench.world.time
        bench.pass(10)
        XCTAssertTrue(bench.monitor.snapshot().isWritable)
    }

    func testABlockIsForgottenWithTheLink() throws {
        let bench = try ReceiverBench()
        bench.tick()
        XCTAssertTrue(bench.monitor.snapshot().isWritable)
        for place in [WirelessPresence.wired, .bluetooth, .absent] {
            bench.world.place = place
            bench.world.isAsleep = true
            bench.tick()
            XCTAssertFalse(bench.monitor.snapshot().isWritable, place.rawValue)
            XCTAssertNil(bench.monitor.labState().read, place.rawValue)
            XCTAssertNil(bench.monitor.labState().backup, place.rawValue)
        }
    }

    // MARK: Frames

    /// By the vendor's capture in the study, row 3.1, and byte for byte for a block that is known.
    func testGoldenFramesOfAWrite() throws {
        let bench = try ReceiverBench()
        XCTAssertNil(bench.perform(effect10))
        let frames = bench.world.writes.map(\.frame)
        XCTAssertEqual(frames.count, 10)
        XCTAssertEqual(Hex.string(frames[0]), "13 04 0A 00 0E 00 03 03 02 00 00 04 04 07 00 0A 20 03 00 73")
        XCTAssertEqual(Hex.string(frames[9]), "13 04 0A 09 02 5A A5 00 00 00 00 00 00 00 00 00 00 00 00 2B")
        XCTAssertEqual(frames, whole(intended10))
        for (index, frame) in frames.enumerated() {
            XCTAssertEqual(Array(frame[0..<5]), [0x13, 0x04, 0x0A, UInt8(index), index == 9 ? 0x02 : 0x0E], "sub nibble 0, true length")
            XCTAssertEqual(frame.count, 20)
        }
    }

    // MARK: The lighting

    func testAWriteOverTheReceiver() throws {
        for firmware in FakeReceiver.Firmware.gathering + [.storesByIndex, .storesInOrder] {
            let bench = try ReceiverBench()
            bench.world.firmware = firmware
            XCTAssertNil(bench.perform(effect10), "\(firmware)")
            XCTAssertEqual(bench.world.block, intended10, "\(firmware)")
            XCTAssertEqual(bench.world.writes.map(\.frame), whole(intended10), "ten frames, each once")
            // Two reads before, half a second apart at least, one after, 0.6 s after the last packet.
            let reads = bench.world.requests.map(\.at), writes = bench.world.writes.map(\.at)
            XCTAssertEqual(bench.world.requests.map(\.read), [.config, .config, .config])
            XCTAssertGreaterThanOrEqual(reads[1] - reads[0], 0.5)
            XCTAssertLessThan(reads[1], writes[0])
            XCTAssertGreaterThanOrEqual(reads[2] - writes[9], 0.6)
            for (one, next) in zip(writes, writes.dropFirst()) { XCTAssertGreaterThanOrEqual(next - one, 0.020 + 0.008 - 0.0001) }
            XCTAssertEqual(try bench.story(), ["fullWrite started", "fullWrite ended written"])
            XCTAssertEqual(bench.monitor.snapshot().config?.effectId, 10, "shown at once")
            XCTAssertEqual(bench.monitor.snapshot().config?.slot, .init(brightness: 3, speed: 1, color: 5))
        }
    }

    func testTheJournalSaysWhatHappened() throws {
        let bench = try ReceiverBench()
        bench.world.echo = { $0 == 3 && $1 == 1 ? .none : .same }
        XCTAssertNil(bench.perform(effect10))
        let lines = try bench.journal()
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0]["id"] as? String, lines[1]["id"] as? String)
        for line in lines {
            XCTAssertEqual(line["link"] as? String, "receiver")
            XCTAssertEqual(line["toolVersion"] as? String, ToolInfo.version)
            XCTAssertEqual(line["before"] as? String, Hex.compact(Fixture.real.bytes).uppercased())
            XCTAssertEqual(line["intended"] as? String, Hex.compact(intended10).uppercased())
        }
        XCTAssertNil(lines[0]["attempts"])
        let attempt = try XCTUnwrap((lines[1]["attempts"] as? [[String: Any]])?.first)
        let packets = try XCTUnwrap(attempt["packets"] as? [[String: Any]])
        XCTAssertEqual(packets.map { $0["index"] as? Int }, Array(0..<10))
        XCTAssertEqual(packets.map { $0["sends"] as? Int }, [1, 1, 1, 2, 1, 1, 1, 1, 1, 1])
        XCTAssertTrue(packets.allSatisfy { $0["echoed"] as? Bool == true && $0["refused"] as? Bool == false })
        XCTAssertEqual((attempt["readBacks"] as? [[String: String]])?.first?["block"], Hex.compact(intended10).uppercased())
        XCTAssertEqual((lines[1]["events"] as? [String])?.first, "07 00 00 00")
        // The start is on disk before the first frame goes out, and a line is never rewritten.
        let second = try ReceiverBench()
        second.world.onWrite = { n in if n == 1 { XCTAssertEqual(try? second.story(), ["fullWrite started"]) } }
        XCTAssertNil(second.perform(effect10))
        let url = second.folder.url.appendingPathComponent("wireless-writes.jsonl")
        let before = try Data(contentsOf: url)
        XCTAssertNil(second.perform(.lighting(.init(effectId: 1))))
        XCTAssertTrue(try Data(contentsOf: url).starts(with: before))
        XCTAssertEqual(try second.journal().count, 4)
    }

    func testValuesThatAreThereAlreadyAreNotWritten() throws {
        let bench = try ReceiverBench()
        XCTAssertNil(bench.perform(.lighting(.init(effectId: Int(Fixture.real[10])))))
        XCTAssertEqual(bench.world.writes, [])
        XCTAssertEqual(try bench.story(), [])
        XCTAssertEqual(bench.world.configReads, 2, "control: it did look")
    }

    /// What goes wrong on the way: what is sent, how it ends, and whether the old block is put back.
    func testWritesThatGoWrong() throws {
        let real = Fixture.real.bytes
        struct Case {
            let name: String
            let set: (FakeReceiver) -> Void
            let code: String?
            /// The packets sent, in order.
            let sent: [Int]
            let block: [UInt8]?
            let story: [String]
        }
        let all = Array(0..<10)
        let put = "fullWrite started", failed = "fullWrite ended notVerified"
        let cases = [
            Case(name: "one echo lost", set: { $0.echo = { $0 == 4 && $1 == 1 ? .none : .same } }, code: nil,
                 sent: [0, 1, 2, 3, 4, 4, 5, 6, 7, 8, 9], block: intended10, story: [put, "fullWrite ended written"]),
            Case(name: "refused twice, then taken", set: { $0.echo = { $0 == 0 && $1 < 3 ? .refusal : .same } }, code: nil,
                 sent: [0, 0] + all, block: intended10, story: [put, "fullWrite ended written"]),
            Case(name: "refused in the command byte once", set: { $0.echo = { $0 == 9 && $1 == 1 ? .commandRefusal : .same } }, code: nil,
                 sent: all + all, block: intended10, story: [put, "fullWrite ended written"]),
            Case(name: "an echo that differs once", set: { $0.echo = { $0 == 2 && $1 == 1 ? .different : .same } }, code: nil,
                 sent: [0, 1, 2, 2, 3, 4, 5, 6, 7, 8, 9], block: intended10, story: [put, "fullWrite ended written"]),
            Case(name: "always refused", set: { $0.echo = { _, _ in .refusal } }, code: "receiver_write_unchanged",
                 sent: [Int](repeating: 0, count: 9), block: real, story: [put, failed, "undo started", "undo ended undone"]),
            Case(name: "ignored", set: { $0.firmware = .ignores }, code: "receiver_write_unchanged",
                 sent: all + all + all, block: real, story: [put, failed, "undo started", "undo ended undone"]),
            Case(name: "spoiled twice, then right", set: { world in
                world.firmware = .corrupts
                world.onWrite = { if $0 == 20 { world.firmware = .storesByIndex } }
            }, code: "receiver_write_undone", sent: all + all + all, block: real, story: [put, failed, "undo started", "undo ended undone"]),
            Case(name: "spoiled for good", set: { $0.firmware = .corrupts; $0.onWrite = { [weak world = $0] n in if n == 5 { world?.block[100] = 9 }; world?.isAsleep = n > 9 } },
                 code: "receiver_write_unknown", sent: all + [0, 0, 0] + [0, 0, 0] + [0, 0, 0], block: nil, story: [put, failed, "undo started", "undo ended unknown"]),
            Case(name: "falls asleep after the write", set: { world in world.onWrite = { if $0 == 10 { world.isAsleep = true } } },
                 code: "receiver_write_unknown", sent: all + [0, 0, 0] + [0, 0, 0] + [0, 0, 0], block: nil,
                 story: [put, failed, "undo started", "undo ended unknown"]),
            Case(name: "never read whole again", set: { $0.isLost = { $0 > 2 && $1 == 7 } }, code: "receiver_write_unknown",
                 sent: all + all + all + all, block: nil, story: [put, failed, "undo started", "undo ended unknown"]),
        ]
        for item in cases {
            let bench = try ReceiverBench()
            item.set(bench.world)
            XCTAssertEqual(bench.perform(effect10), item.code, item.name)
            XCTAssertEqual(bench.world.indexes, item.sent, item.name)
            if let block = item.block { XCTAssertEqual(bench.world.block, block, item.name) }
            XCTAssertEqual(try bench.story(), item.story, item.name)
            XCTAssertTrue(bench.world.writes.allSatisfy { whole(intended10).contains($0.frame) || whole(real).contains($0.frame) }, item.name)
            if item.block == nil { XCTAssertFalse(bench.monitor.snapshot().isWritable, "\(item.name): nobody knows the block") }
        }
    }

    /// Nothing is sent when anything is missing. The first line is the control: there it is.
    func testNothingIsSentWhenAPreconditionFails() throws {
        struct Case {
            let name: String
            var isOn = true
            var hasBackup = true
            var isCalibrated = true
            var folder: (URL) throws -> Void = { _ in }
            var set: (FakeReceiver) -> Void = { _ in }
            let code: String?
        }
        let journal = "wireless-writes.jsonl"
        let cases = [
            Case(name: "control", code: nil),
            Case(name: "switched off", isOn: false, code: "receiver_writes_off"),
            Case(name: "on the cable", set: { $0.place = .wired }, code: "not_on_receiver"),
            Case(name: "over Bluetooth", set: { $0.place = .bluetooth }, code: "not_on_receiver"),
            Case(name: "no receiver", set: { $0.place = .absent }, code: "not_on_receiver"),
            Case(name: "no permission", set: { $0.permission = .denied }, code: "receiver_no_access"),
            Case(name: "no backup", hasBackup: false, code: "receiver_no_backup"),
            Case(name: "the only backup is damaged", folder: { folder in
                let root = Backup.root(in: folder)
                let id = try FileManager.default.contentsOfDirectory(atPath: root.path)[0]
                try Data(Fixture.real([50: 9]).bytes).write(to: root.appendingPathComponent(id).appendingPathComponent("config.bin"))
            }, code: "receiver_no_backup"),
            Case(name: "the original is gone", folder: { folder in
                let entries = Backup.list(root: Backup.root(in: folder))
                try OriginalBackup.keep(among: entries, in: folder)
                try ReceiverBench.addBackup(in: folder, at: 100)
                try FileManager.default.removeItem(at: Backup.root(in: folder).appendingPathComponent(entries[0].id))
            }, code: "receiver_no_backup"),
            Case(name: "not calibrated", isCalibrated: false, code: "not_calibrated"),
            Case(name: "a key is held", set: { $0.isKeyHeld = true }, code: "keys_in_use"),
            Case(name: "asleep", set: { $0.isAsleep = true }, code: "receiver_not_answering"),
            Case(name: "a packet never comes", set: { $0.isLost = { $1 == 7 } }, code: "receiver_read_incomplete"),
            Case(name: "the second read is not whole", set: { $0.isLost = { $0 > 1 && $1 == 2 } }, code: "receiver_read_incomplete"),
            Case(name: "changes by itself between the reads", set: { world in world.onConfigRead = { if $0 == 2 { world.block[72] ^= 1 } } },
                 code: "receiver_read_unsteady"),
            Case(name: "no end mark", set: { $0.block[127] = 0 }, code: "receiver_read_incomplete"),
            Case(name: "no journal", folder: { try FileManager.default.createDirectory(at: $0.appendingPathComponent(journal), withIntermediateDirectories: true) },
                 code: "receiver_no_journal"),
        ]
        for item in cases {
            for job in [effect10, .experiment(.y1)] {
                if case .experiment = job, item.code == "not_calibrated" { continue } // it changes no slot
                let bench = try ReceiverBench(isRound2Open: true, isOn: item.isOn, hasBackup: item.hasBackup, isCalibrated: item.isCalibrated, change: item.folder)
                item.set(bench.world)
                XCTAssertEqual(bench.perform(job), item.code, "\(item.name), \(job)")
                XCTAssertEqual(bench.world.writes.isEmpty, item.code != nil, "\(item.name), \(job)")
                if item.code == nil { XCTAssertEqual(bench.world.writes.count, 10, "control: writes are counted") }
                if item.code != nil, item.name != "no journal" { XCTAssertEqual(try bench.story(), [], item.name) }
            }
        }
    }

    /// Values the edit does not know, and effects that are none, end before anything is written down.
    func testValuesOutOfRangeAreRefused() throws {
        for (change, code) in [
            (ReceiverEditing.Lighting(effectId: 9), "out_of_range"), (.init(effectId: 99), "out_of_range"), (.init(brightness: 5), "out_of_range"),
            (.init(speed: 5), "out_of_range"), (.init(color: 8), "out_of_range"), (.init(effectId: 0, brightness: 1), "effect_not_adjustable"),
        ] {
            let bench = try ReceiverBench()
            XCTAssertEqual(bench.perform(.lighting(change)), code)
            XCTAssertEqual(bench.world.writes, [])
        }
    }

    /// The guard, against an edit with a bug: every offset that is not the effect's own.
    func testTheGuardStopsAnEditThatStrays() throws {
        let allowed: Set = [9, 10, 76, 77]
        var stopped = 0
        for offset in 0..<128 {
            let bench = try ReceiverBench()
            bench.desk.editing.compute = { edit, current, calibration in
                var bytes = try edit.result(from: current, calibration: calibration).bytes
                bytes[offset] ^= 0x01
                return ValidatedConfig(bytes) ?? current
            }
            let code = bench.perform(effect10)
            if offset >= 126 { continue } // cannot be a `ValidatedConfig` at all
            XCTAssertEqual(code, allowed.contains(offset) ? nil : "edit_out_of_bounds", "\(offset)")
            XCTAssertEqual(bench.world.writes.isEmpty, !allowed.contains(offset), "\(offset)")
            if !allowed.contains(offset) { stopped += 1 }
        }
        XCTAssertEqual(stopped, 122)
    }

    /// The second belt, on the way from the baseline to a target.
    func testATargetNeverDiffersInTheFourUntouchableBytes() throws {
        let bench = try ReceiverBench()
        let baseline = try self.baseline(bench.world)
        for offset in 0..<128 {
            let isUntouchable = [14, 25, 126, 127].contains(offset)
            let edit: ([UInt8]) -> [UInt8] = { var bytes = $0; bytes[offset] ^= 0x40; return bytes }
            if isUntouchable { XCTAssertThrowsError(try ReceiverTarget(baseline, edit: edit), "\(offset)") } else {
                XCTAssertNoThrow(try ReceiverTarget(baseline, edit: edit), "\(offset)")
            }
        }
        for size in [0, 127, 129] { XCTAssertThrowsError(try ReceiverTarget(baseline) { _ in [UInt8](repeating: 0, count: size) }) }
    }

    private func reads(_ world: FakeReceiver, pause: TimeInterval) throws -> [ReceiverBlock] {
        let rest = WirelessRest(now: { world.time }, isQuiet: { true }, isAnyKeyDown: { false })
        return try world.withReceiver { channel in
            (0..<2).compactMap { n in
                if n == 1 { while channel.nextReport(within: pause) != nil {} }
                return ReceiverRead.take(from: channel, over: ReceiverConnection(id: nil), rest: rest, next: channel.nextReport, log: { _ in }).block
            }
        }.get()
    }

    private func baseline(_ world: FakeReceiver) throws -> ReceiverBaseline {
        let blocks = try reads(world, pause: 0.5)
        return try XCTUnwrap(ReceiverBaseline(blocks[0], blocks[1]))
    }

    func testABaselineIsTwoEqualReadsHalfASecondApart() throws {
        let world = FakeReceiver()
        let far = try reads(world, pause: 0.5)
        XCTAssertNotNil(ReceiverBaseline(far[0], far[1]), "control")
        XCTAssertNil(ReceiverBaseline(far[1], far[0]), "in this order")
        XCTAssertNil(ReceiverBaseline(far[0], far[0]), "one read is not two")
        let near = try reads(world, pause: 0.01)
        XCTAssertNil(ReceiverBaseline(near[0], near[1]))
        world.block[72] ^= 1
        XCTAssertNil(ReceiverBaseline(far[0], try reads(world, pause: 0)[0]), "not the same")
    }

    /// In the middle of a write a key delays the next packet, and one that stays down ends it.
    func testNoPacketGoesOutWhileAKeyIsHeld() throws {
        let bench = try ReceiverBench()
        let world = bench.world
        world.onWrite = { n in if n == 4 { world.isKeyHeld = true } }
        XCTAssertEqual(bench.perform(effect10), "receiver_write_unknown")
        XCTAssertEqual(world.indexes, [0, 1, 2, 3], "not one more, not even to put things back")
        // All the while down from the first packet on: then nothing was sent, and nothing is put back.
        let other = try ReceiverBench()
        other.world.onConfigRead = { [world = other.world] n in if n == 2 { world.lastKeyAt = world.time; world.isKeyHeld = true } }
        XCTAssertEqual(other.perform(effect10), "receiver_write_unchanged")
        XCTAssertEqual(other.world.writes, [])
        XCTAssertEqual(try other.story(), ["fullWrite started", "fullWrite ended notVerified"])
    }

    // MARK: One read before a write is enough when the one before it is known

    /// The requests of a write: those before its first packet, and all of them.
    private func reads(of job: ReceiverJob, on bench: ReceiverBench, expecting code: String? = nil) -> (before: Int, all: Int) {
        let reads = bench.world.configReads, writes = bench.world.writes.count
        XCTAssertEqual(bench.perform(job), code)
        let first = bench.world.writes.dropFirst(writes).first?.at ?? .infinity
        let times = bench.world.requests.filter { $0.read == .config }.dropFirst(reads).map(\.at)
        return (times.count { $0 < first }, times.count)
    }

    private let effect1 = ReceiverJob.lighting(.init(effectId: 1))

    func testTheNewestReadCountsAsTheFirstOfTheTwo() throws {
        let bench = try ReceiverBench()
        bench.tick() // the reader's own
        bench.world.time += 60
        let start = bench.world.time
        XCTAssertTrue(reads(of: effect10, on: bench) == (1, 2), "one before, one after")
        XCTAssertLessThan(bench.world.writes[0].at - start, 0.5, "and so under half a second to the first packet")
        // The read that checked this write serves the next one, at once.
        XCTAssertTrue(reads(of: effect1, on: bench) == (1, 2))
        XCTAssertEqual(bench.world.block, Fixture.real([10: 1, 76: 3, 77: 0x15]).bytes)
        for (one, next) in zip(bench.world.requests, bench.world.requests.dropFirst()) { XCTAssertGreaterThanOrEqual(next.at - one.at, 0.5) }
        // Control: with no read to go by there are two.
        XCTAssertTrue(reads(of: effect10, on: try ReceiverBench()) == (2, 3))
    }

    /// The owner changed something with the Fn keys since: then the fresh read is the first of two.
    func testAChangeSinceTheNewestReadIsReadTwice() throws {
        let bench = try ReceiverBench()
        bench.tick()
        bench.world.block[72] = 2
        XCTAssertTrue(reads(of: effect10, on: bench) == (2, 3))
        var expected = intended10
        expected[72] = 2
        XCTAssertEqual(bench.world.block, expected, "what was changed on the keyboard is kept")
        // It goes on changing: no two reads alike in a row, the one before included, and nothing is sent.
        let restless = try ReceiverBench()
        restless.tick()
        restless.world.onConfigRead = { [world = restless.world] _ in world.block[72] ^= 1 }
        XCTAssertTrue(reads(of: effect10, on: restless, expecting: "receiver_read_unsteady") == (2, 2))
        XCTAssertEqual(restless.world.writes, [])
    }

    /// Whatever ends a connection, or may have, ends what was read over it. The last line is the control.
    func testTheNewestReadIsForgottenWithTheConnection() throws {
        let cases: [(name: String, change: (ReceiverBench) -> Void, before: Int)] = [
            ("another receiver, or the same one plugged in again, and nobody noticed", { $0.world.connectionID = 2 }, 2),
            ("the system does not say which", { $0.world.connectionID = nil }, 2),
            ("the cable came and went", { $0.world.place = .wired; $0.tick(); $0.world.place = .receiver }, 2),
            ("the receiver went and came", { $0.world.place = .absent; $0.tick(); $0.world.place = .receiver }, 2),
            ("the permission went and came", { bench in
                bench.world.permission = .denied
                XCTAssertEqual(bench.perform(self.effect10), "receiver_no_access")
                bench.world.permission = .granted
            }, 2),
            ("a write that could not open it", { bench in
                bench.world.openFailure = .refused(5)
                XCTAssertEqual(bench.perform(self.effect10), "receiver_not_opened")
                bench.world.openFailure = nil
            }, 2),
            ("a read that could not open it", { $0.world.openFailure = .refused(5); $0.world.lastKeyAt = $0.world.time; $0.pass(8); $0.world.openFailure = nil }, 2),
            ("nothing", { _ in }, 1),
        ]
        for item in cases {
            let bench = try ReceiverBench()
            bench.tick()
            XCTAssertEqual(bench.world.configReads, 1, "control")
            item.change(bench)
            XCTAssertEqual(reads(of: effect10, on: bench).before, item.before, item.name)
        }
        // Without an id not even two writes in a row belong together.
        let bench = try ReceiverBench()
        bench.world.connectionID = nil
        bench.tick()
        for job in [effect10, effect1] { XCTAssertEqual(reads(of: job, on: bench).before, 2) }
    }

    /// A read that failed or came in part takes the place of the whole one before it.
    func testAFailedReadIsTheNewestToo() throws {
        for (name, spoil) in [
            ("in part", { $0.isLost = { $0 > 1 && $1 == 4 } }), ("no answer", { $0.isAsleep = true }), ("no end mark", { $0.block[127] = 0 }),
        ] as [(String, (FakeReceiver) -> Void)] {
            let bench = try ReceiverBench()
            bench.tick()
            spoil(bench.world)
            bench.world.lastKeyAt = bench.world.time
            bench.pass(12)
            XCTAssertGreaterThan(bench.world.configReads, 1, "control: it read again")
            bench.world.isLost = { _, _ in false }
            bench.world.isAsleep = false
            bench.world.block = Fixture.real.bytes
            XCTAssertEqual(reads(of: effect10, on: bench).before, 2, name)
        }
    }

    /// Once a packet has gone out, no read from before it counts, even if none came after it.
    func testAPacketEndsWhatWasReadBefore() throws {
        let bench = try ReceiverBench()
        let world = bench.world
        bench.tick()
        world.onWrite = { n in if n == 1 { world.isKeyHeld = true } }
        XCTAssertEqual(bench.perform(effect10), "receiver_write_unknown", "a key stayed down, so nothing was read back")
        XCTAssertEqual(world.indexes, [0], "control")
        world.isKeyHeld = false
        XCTAssertEqual(reads(of: effect10, on: bench).before, 2)
    }

    /// Straight after a read the next one waits until they are half a second apart, by itself and not
    /// because of anybody else's pause.
    func testAReadThatIsTooYoungIsWaitedFor() throws {
        let bench = try ReceiverBench()
        let world = bench.world
        let rest = WirelessRest(now: { world.time }, isQuiet: { true }, isAnyKeyDown: { false })
        let connection = ReceiverConnection(id: 1)
        let ended = try world.withReceiver { channel in
            _ = ReceiverRead.take(from: channel, over: connection, rest: rest, next: channel.nextReport, log: { _ in })
            let ended = connection.newest?.endedAt
            let writer = ReceiverWriter(
                channel: channel, connection: connection, rest: rest, notBefore: -.infinity, editing: bench.desk.editing, journal: bench.desk.journal,
                date: { Date() }, log: { _ in })
            _ = try? writer.writeLighting(.init(effectId: 1))
            return ended
        }.get()
        XCTAssertEqual(world.configReads, 3, "one, then one before and one after the write")
        XCTAssertGreaterThanOrEqual(world.requests[1].at - (try XCTUnwrap(ended)), ReceiverBaseline.apart)
        XCTAssertEqual(world.writes.count, 10)
    }

    func testWhatCanBeAnAnswerToAPacket() throws {
        // Of all commands only 04 and 84 can be such an answer; a damaged frame and another report cannot.
        let packet = ReceiverTarget(try baseline(FakeReceiver())).packet(0)
        let answering = (0...255).filter { command in
            packet.answer(in: WirelessFixture.packet(UInt8(command), count: 10, index: 0, [1, 2, 3])) != nil
        }
        XCTAssertEqual(answering, [0x04, 0x84])
        var damaged = WirelessFixture.packet(0x84, count: 10, index: 0, [1, 2, 3])
        damaged[7] ^= 1
        XCTAssertNil(packet.answer(in: damaged))
        for id in [0x03, 0x04, 0x05, 0x07] as [UInt8] {
            var frame = [id] + packet.frame.dropFirst().dropLast()
            frame.append(frame.reduce(0, &+))
            XCTAssertNil(packet.answer(in: frame), "report \(id)")
        }
    }

    // MARK: The comparison

    func testTheComparisonWithTheNewestBackup() throws {
        let bench = try ReceiverBench()
        let newest = try ReceiverBench.addBackup(in: bench.folder.url, Fixture.real([14: 1, 40: 7]).block, at: 500)
        bench.world.block = Fixture.real([14: 2]).bytes
        bench.tick()
        XCTAssertEqual(bench.monitor.labState().backup, .init(with: newest, changes: [.init(offset: 14, before: 1, after: 2), .init(offset: 40, before: 7, after: 0)]))
        bench.world.isLost = { _, index in index == 3 }
        bench.world.lastKeyAt = bench.world.time
        bench.pass(20)
        XCTAssertNil(bench.monitor.labState().backup, "no whole read, no comparison")
        XCTAssertEqual(bench.monitor.labState().read?.isComplete, false)
    }

    // MARK: The switch

    func testTheSwitchIsOffUntilItIsSavedOn() throws {
        for text in ["{}", #"{"experiments":{}}"#, #"{"experiments":{"receiverWrites":1}}"#, #"{"experiments":{"receiverWrites":"true"}}"#, #"{"experiments":true}"#] {
            let folder = try TemporaryFolder()
            try Data(text.utf8).write(to: folder.url.appendingPathComponent("preferences.json"))
            XCTAssertFalse(ExperimentsSetting(store: PreferencesStore(directory: folder.url)).allowsReceiverWrites, text)
        }
        let folder = try TemporaryFolder()
        let url = folder.url.appendingPathComponent("preferences.json")
        try Data(#"{"language":"vi","later":{"a":1}}"#.utf8).write(to: url)
        let store = PreferencesStore(directory: folder.url)
        let setting = ExperimentsSetting(store: store)
        XCTAssertFalse(setting.allowsReceiverWrites)
        try setting.setReceiverWrites(true)
        XCTAssertTrue(setting.allowsReceiverWrites)
        XCTAssertTrue(ExperimentsSetting(store: store).allowsReceiverWrites, "remembered")
        XCTAssertEqual(
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary),
            ["language": "vi", "later": ["a": 1], "experiments": ["receiverWrites": true, "bluetoothWrites": false, "bluetoothLighting": false, "showLab": false]])
        try setting.setReceiverWrites(false)
        XCTAssertFalse(ExperimentsSetting(store: store).allowsReceiverWrites)
        // In a check there is no store, and no way to switch it on; nor when it cannot be saved.
        let check = ExperimentsSetting(store: nil)
        XCTAssertThrowsError(try check.setReceiverWrites(true))
        XCTAssertFalse(check.allowsReceiverWrites)
        let file = folder.url.appendingPathComponent("file")
        try Data().write(to: file)
        let blocked = ExperimentsSetting(store: PreferencesStore(directory: file))
        XCTAssertThrowsError(try blocked.setReceiverWrites(true))
        XCTAssertFalse(blocked.allowsReceiverWrites)
    }

    // MARK: The page's side

    private final class Replies: @unchecked Sendable { var all: [BridgeService.Reply] = [] }

    private func bridge(_ bench: ReceiverBench, _ access: BridgeService.Access = .full) -> BridgeService {
        BridgeService(
            controller: Controller(
                openTransport: { XCTFail("not the cable's business"); throw Hi75Error.deviceNotFound }, listDevices: { [] }, supportDirectory: bench.folder.url),
            access: access, wireless: bench.monitor, language: LanguageSetting(.vi, store: nil) { _ in },
            setup: SetupSetting(SetupProgress(), store: nil), openSettings: {}, reopen: {})
    }

    private func send(_ method: String, _ params: [String: Any], to service: BridgeService, _ bench: ReceiverBench) throws -> BridgeService.Reply {
        let replies = Replies()
        service.submit(["method": method, "params": params], from: BridgeSender(isMainFrame: true, scheme: "hi75", host: "app", port: 0)) { replies.all.append($0) }
        bench.monitor.queue.sync {}
        XCTAssertEqual(replies.all.count, 1, "\(method): one answer")
        return try XCTUnwrap(replies.all.first)
    }

    private static func code(_ reply: BridgeService.Reply) -> String? { if case .failure(let failure) = reply { failure.code } else { nil } }

    func testThePageSwitchesItOnAndSetsTheLighting() throws {
        let bench = try ReceiverBench(isOn: false)
        bench.tick()
        let service = bridge(bench)
        XCTAssertEqual(Self.code(try send("receiverLighting", ["effectId": 8], to: service, bench)), "receiver_writes_off")
        XCTAssertNil(Self.code(try send("labSetShown", ["isOn": true], to: service, bench)))
        XCTAssertTrue(bench.monitor.labState().isShown)
        XCTAssertEqual(Self.code(try send("receiverLighting", ["effectId": 8], to: service, bench)), "receiver_writes_off", "showing the lab allows nothing")
        XCTAssertNil(Self.code(try send("labSetWrites", ["isOn": true], to: service, bench)))
        XCTAssertEqual(bench.world.writes, [])
        XCTAssertNil(Self.code(try send("receiverLighting", ["effectId": 10, "brightness": 3, "speed": 1, "color": 5], to: service, bench)))
        XCTAssertEqual(bench.world.block, intended10)
        XCTAssertNil(Self.code(try send("labSetWrites", ["isOn": false], to: service, bench)))
        XCTAssertEqual(Self.code(try send("receiverLighting", ["effectId": 1], to: service, bench)), "receiver_writes_off")
    }

    func testMalformedRequestsAndChecksWriteNothing() throws {
        let bench = try ReceiverBench()
        let malformed: [(String, [String: Any])] = [
            ("labRun", [:]), ("labRun", ["experiment": "X1"]), ("labRun", ["experiment": "Y4"]), ("labRun", ["experiment": "y1"]),
            ("labRun", ["experiment": "Y1", "packet": 3]), ("labRun", ["experiment": "Y3", "isRestarted": 1]), ("labRun", ["isRestarted": true]), ("labRun", ["index": 0]),
            ("labCensusStart", ["reads": 1]), ("labCensusStop", ["a": 1]),
            ("receiverLighting", [:]), ("receiverLighting", ["effectId": "8"]), ("receiverLighting", ["effectId": 1.5]), ("receiverLighting", ["sleepTimer": 1]),
            ("receiverLighting", ["effectId": 8, "rawHex": "00"]), ("labSetWrites", [:]), ("labSetWrites", ["isOn": 1]), ("labSetWrites", ["isOn": "true"]),
            ("labSetShown", [:]), ("labSetShown", ["isOn": 1]), ("labSetShown", ["isOn": true, "a": 1]),
            ("labState", ["a": 1]), ("labSetBluetoothWrites", [:]), ("labSetBluetoothWrites", ["isOn": 1]), ("labBluetoothRun", [:]),
            ("labBluetoothRun", ["experiment": "B1"]), ("labBluetoothRun", ["experiment": "B3", "block": ""]), ("labBluetoothRun", ["experiment": "b1", "block": ""]),
            ("labBluetoothRun", ["experiment": "B1", "block": 0]), ("labBluetoothRun", ["experiment": "B1", "block": "", "packet": 3]),
            ("labSetBluetoothLighting", [:]), ("labSetBluetoothLighting", ["isOn": 1]), ("bluetoothLightingReview", ["isOn": true]), ("bluetoothLighting", [:]),
            ("bluetoothLighting", ["effectId": "8"]), ("bluetoothLighting", ["effectId": 1.5]), ("bluetoothLighting", ["sleepTimer": 1]),
            ("bluetoothLighting", ["effectId": 8, "block": "00"]),
        ]
        for (method, params) in malformed { XCTAssertEqual(Self.code(try send(method, params, to: bridge(bench), bench)), "invalid_params", "\(method) \(params)") }
        // Were a check given the real thing by mistake, its bridge would still refuse.
        let check = bridge(bench, .readOnly)
        for (method, params) in [("labRun", ["experiment": "Y1"]), ("labCensusStart", [:]), ("labCensusStop", [:]), ("receiverLighting", ["effectId": 8]), ("labSetWrites", ["isOn": true]),
            ("labSetShown", ["isOn": true]), ("labSetShown", ["isOn": false]),
            ("labSetBluetoothWrites", ["isOn": true]), ("labSetBluetoothWrites", ["isOn": false]), ("labBluetoothRun", ["experiment": "B1", "block": ""]),
            ("labSetBluetoothLighting", ["isOn": true]), ("labSetBluetoothLighting", ["isOn": false]), ("bluetoothLighting", ["effectId": 8]), ("bluetoothLightingReview", [:])] as [(String, [String: Any])] {
            XCTAssertEqual(Self.code(try send(method, params, to: check, bench)), "read_only", method)
        }
        XCTAssertNil(Self.code(try send("labState", [:], to: check, bench)))
        XCTAssertEqual(bench.world.writes, [])
        XCTAssertEqual(try bench.story(), [])
    }

    /// Quitting waits for a write that was accepted, and none is accepted afterwards.
    func testClosingWaitsForAWrite() throws {
        let bench = try ReceiverBench()
        let order = Replies()
        let gate = DispatchSemaphore(value: 0)
        bench.world.onWrite = { if $0 == 1 { gate.wait() } }
        let service = bridge(bench)
        let sender = BridgeSender(isMainFrame: true, scheme: "hi75", host: "app", port: 0)
        let written = expectation(description: "written"), closed = expectation(description: "closed")
        service.submit(["method": "receiverLighting", "params": ["effectId": 10]], from: sender) { order.all.append($0); written.fulfill() }
        service.close {
            XCTAssertEqual(order.all.count, 1, "the write came first")
            closed.fulfill()
        }
        service.submit(["method": "receiverLighting", "params": ["effectId": 1]], from: sender) { XCTAssertEqual(Self.code($0), "closing") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { gate.signal() }
        wait(for: [written, closed], timeout: 10, enforceOrder: true)
        XCTAssertEqual(bench.world.block[10], 10)
        XCTAssertEqual(bench.world.writes.count, 10)
    }

    func testEveryRefusalSpeaksBothLanguages() {
        let failures = ReceiverRefusal.allCases.map(\.failure)
        XCTAssertEqual(Set(failures.map(\.code)).count, failures.count)
        for failure in failures {
            XCTAssertNotEqual(failure.message.vi, failure.message.en, failure.code)
            XCTAssertEqual(BridgeFailure(ReceiverRefusal.allCases[failures.firstIndex(of: failure)!]), failure)
        }
        XCTAssertEqual(failures.count, 17)
    }

    func testLogLinesOfAWrite() throws {
        let bench = try ReceiverBench()
        XCTAssertNil(bench.perform(effect10))
        let lines = bench.world.log.map(\.text)
        for line in [
            "write fullWrite: started", "packet 0, send 1: kIOReturnSuccess 0x00000000", "packet 0: echo after 8 ms", "packet 9: echo after 27 ms",
            "event: 07 00 00 00", "write fullWrite: written",
        ] {
            XCTAssertTrue(lines.contains(line), "\(line) is missing in \(lines)")
        }
    }
}
