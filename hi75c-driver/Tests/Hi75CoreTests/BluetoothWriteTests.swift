import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// The two experiments that write over Bluetooth, against keyboards made up for the purpose.
final class BluetoothWriteTests: XCTestCase {
    /// The frames of a whole write, made without the code under test.
    private func frames(_ block: [UInt8]) -> [[UInt8]] {
        (0..<10).map { index in
            let payload = Array(block[index * 14..<min(index * 14 + 14, 128)])
            let body = [0x13, 0x04, 0x0A, UInt8(index), UInt8(payload.count)] + payload
            let padded = body + [UInt8](repeating: 0, count: 19 - body.count)
            return padded + [UInt8(padded.reduce(0) { $0 + Int($1) } % 256)]
        }
    }

    private func overBluetooth(_ block: [UInt8]) -> [UInt8] {
        var bytes = block
        bytes[14] = 2
        return bytes
    }

    private func ready(_ change: (FakeBluetooth) -> Void = { _ in }) throws -> BluetoothBench {
        let bench = try BluetoothBench()
        change(bench.world)
        try bench.gather()
        XCTAssertEqual(bench.problems, [])
        return bench
    }

    /// B1, and the whole read over the receiver that opens B2, and what B2 needs.
    private func readyForB2(_ change: (FakeBluetooth) -> Void = { _ in }) throws -> BluetoothBench {
        let bench = try ready(change)
        XCTAssertNil(bench.run(.b1))
        try bench.gather()
        XCTAssertEqual(bench.state.steps.map(\.isEnabled), [true, true])
        return bench
    }

    // MARK: B1 and B2 as hoped

    func testB1SendsBackWhatWasRead() throws {
        let bench = try ready()
        let before = overBluetooth(bench.world.block)
        let state = bench.state
        XCTAssertEqual(state.block, ReceiverBlock.hex(before))
        XCTAssertEqual(state.reads, 40)
        XCTAssertEqual(state.packets.map(\.origin), (0..<10).map { [3, 7].contains($0) ? "carried" : "bluetooth" })
        XCTAssertEqual(state.packets.map(\.seen), [40, 40, 8, 0, 8, 32, 8, 0, 16, 32])
        XCTAssertEqual(state.packets.compactMap(\.payload).joined(), ReceiverBlock.hex(before))
        XCTAssertEqual(state.steps.map(\.isEnabled), [true, false])
        XCTAssertEqual(state.steps.map(\.block), [state.block, nil])
        XCTAssertEqual(state.steps[0].intended, [])
        XCTAssertEqual(state.steps[1].refusal?.code, "bluetooth_not_yet")

        let reads = bench.world.bluetoothReads
        XCTAssertNil(bench.run(.b1))
        XCTAssertEqual(bench.world.writes.map(\.frame), frames(before))
        XCTAssertEqual(bench.world.bluetoothReads - reads, 5 + 10)
        for (echo, next) in zip(bench.world.echoedAt, bench.world.writes.dropFirst()) { XCTAssertGreaterThanOrEqual(next.at - echo, 0.02 - 1e-9) }
        let run = try XCTUnwrap(bench.last(.b1))
        XCTAssertEqual(run.verdict, .nothingWrongSeen)
        XCTAssertEqual(run.carried, [3, 7])
        XCTAssertEqual(run.intended, [])
        XCTAssertEqual(run.packets.map(\.index), Array(0..<10))
        XCTAssertEqual(run.packets.map(\.echoMs), Array(repeating: 30, count: 10))
        XCTAssertEqual(run.packets.map(\.sendStatus), Array(repeating: 0, count: 10))
        XCTAssertEqual(run.reads.count, 10)
        XCTAssertTrue(run.isStoredSeen)
        XCTAssertEqual(run.events.map(\.text), ["07 00 00 00"])
        XCTAssertEqual(run.events.map(\.afterMs), [900])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(run.reads.first).afterMs, 600)
        for (one, next) in zip(run.reads, run.reads.dropFirst()) { XCTAssertGreaterThanOrEqual(next.afterMs - one.afterMs, 600) }

        // Nothing is left to write a second time with, and B2 waits for the receiver.
        XCTAssertEqual(bench.problems, ["no_reads", "receiver_written"])
        XCTAssertNil(run.check)
        try bench.census()
        XCTAssertEqual(bench.problems, ["receiver_written"])
        XCTAssertEqual(bench.state.steps.map(\.refusal?.code), ["bluetooth_not_gathered", "bluetooth_not_yet"])
    }

    func testTheJournalAndTheLogTellItAll() throws {
        let bench = try ready()
        let before = overBluetooth(bench.world.block)
        XCTAssertNil(bench.run(.b1))
        let lines = try bench.journal()
        XCTAssertEqual(lines.map { $0["phase"] as? String }, ["started", "ended"])
        for line in lines {
            XCTAssertEqual([line["link"], line["kind"], line["before"], line["intended"]].map { $0 as? String }, ["bluetooth", "B1", ReceiverBlock.hex(before), ReceiverBlock.hex(before)])
            XCTAssertEqual(line["origins"] as? [String], (0..<10).map { [3, 7].contains($0) ? "carried" : "bluetooth" })
            XCTAssertEqual(line["id"] as? String, lines[0]["id"] as? String)
        }
        let end = lines[1]
        XCTAssertEqual(end["verdict"] as? String, "nothingWrongSeen")
        XCTAssertEqual((end["packets"] as? [[String: Any]])?.map { $0["echoMs"] as? Int }, Array(repeating: 30, count: 10))
        let reads = try XCTUnwrap(end["reads"] as? [[String: Any]])
        XCTAssertEqual(reads.count, 10)
        let first = try XCTUnwrap((reads[0]["packets"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["index"] as? Int, 0)
        XCTAssertEqual(first["payload"] as? String, ReceiverBlock.hex(Array(before[0..<14])))
        XCTAssertEqual((end["events"] as? [[String: Any]])?.first?["afterMs"] as? Int, 900)
        let log = bench.world.log.map(\.text)
        for line in ["Bluetooth write B1: started", "Bluetooth packet 3: kIOReturnSuccess 0x00000000", "Bluetooth packet 9: echo after 30 ms", "B1: read 10", "Bluetooth write B1: nothingWrongSeen"] {
            XCTAssertTrue(log.contains(line), line)
        }
    }

    func testB2ChangesTheEffectAlone() throws {
        let bench = try readyForB2()
        let before = overBluetooth(bench.world.block)
        let written = bench.world.writes.count
        // The page shows the block as it goes out, and only that one is a yes.
        let step = bench.state.steps[1]
        XCTAssertEqual(step.intended, [ByteChange(offset: 10, before: before[10], after: 1)])
        XCTAssertNotEqual(step.block, bench.state.block)
        XCTAssertEqual(bench.run(.b2, shown: bench.state.block), "bluetooth_not_as_shown")
        XCTAssertEqual(bench.world.writes.count, written)
        XCTAssertNil(bench.run(.b2, shown: step.block))
        XCTAssertEqual(bench.world.writes.dropFirst(written).flatMap { $0.frame[5..<5 + Int($0.frame[4])] }, try XCTUnwrap(ReceiverBlock.bytes(ofHex: XCTUnwrap(step.block))))
        let run = try XCTUnwrap(bench.last(.b2))
        XCTAssertEqual(run.verdict, .applied)
        XCTAssertEqual(run.intended.map(\.offset), [10])
        var intended = before
        intended[10] = try XCTUnwrap(run.intended.first).after
        XCTAssertNotEqual(intended[10], 18)
        XCTAssertEqual(bench.world.writes.dropFirst(written).map(\.frame), frames(intended))
        XCTAssertEqual(overBluetooth(bench.world.block), intended)
        XCTAssertFalse(bench.state.isLocked)
    }

    // MARK: Every model, every answer

    /// Whatever the keyboard does: what goes out is the beginning of the ten packets of the intended
    /// block, once each, and ends with the first bad answer. A result with something wrong in it locks.
    func testWhateverHappensTheSendingIsAPrefixAndBadEndsLock() throws {
        var verdicts: [BluetoothVerdict: Int] = [:], kinds: [BluetoothRun.Check.Kind: Int] = [:]
        var cases = 0
        for experiment in BluetoothExperiment.allCases {
            for firmware in FakeBluetooth.Firmware.allCases {
                for deliversAll in [false, true] {
                    for echo in FakeBluetooth.Echo.allCases {
                        for packet in echo == .same ? [0] : Array(0..<10) {
                            let name = "\(experiment) \(firmware) all:\(deliversAll) \(echo) at \(packet)"
                            let bench = try experiment == .b1 ? ready() : readyForB2()
                            let world = bench.world
                            let before = overBluetooth(world.block), written = world.writes.count
                            world.firmware = firmware
                            // Else what the real keyboard mostly sends, which leaves out 2, 3, 4, 6 and 7.
                            world.arrives = { deliversAll ? Array(0..<10) : FakeBluetooth.common($0) }
                            world.echo = { $0 == packet ? echo : .same }
                            XCTAssertNil(bench.run(experiment), name)
                            let run = try XCTUnwrap(bench.last(experiment), name)
                            var intended = before
                            if experiment == .b2 {
                                XCTAssertEqual(run.intended.map(\.offset), [10], name)
                                intended[10] = run.intended[0].after
                            }
                            // What was sent.
                            let sent = world.writes.dropFirst(written).map(\.frame)
                            XCTAssertEqual(sent, Array(frames(intended).prefix(echo == .same ? 10 : packet + 1)), name)
                            XCTAssertEqual(run.packets.map(\.isEchoed), sent.indices.map { echo == .same || $0 < packet }, name)

                            // What it says, worked out from what the reads brought and nothing else.
                            let pieces = run.reads.flatMap(\.packets)
                            func holds(_ block: [UInt8], _ piece: BluetoothRun.Read.Packet) -> Bool {
                                piece.payload == ReceiverBlock.hex(Array(block[piece.index * 14..<min(piece.index * 14 + 14, 128)]))
                            }
                            if pieces.contains(where: { !holds(before, $0) && !holds(intended, $0) }) { XCTAssertEqual(run.verdict, .unexpected, name) }
                            if sent.count < 10, pieces.contains(where: { !holds(before, $0) }) { XCTAssertEqual(run.verdict, .unexpected, name) }
                            if pieces.isEmpty { XCTAssertEqual(run.verdict, sent.count == 10 ? .unknown : .silentEarly, name) }
                            if echo != .same { XCTAssertFalse([.nothingWrongSeen, .applied, .notApplied].contains(run.verdict), name) }
                            if run.verdict == .applied { // True of all that can be seen; for the rest there is the check over the receiver.
                                let wrong = zip(overBluetooth(world.block), intended).enumerated().filter { $1.0 != $1.1 }.map(\.offset)
                                XCTAssertEqual(wrong, firmware == .spoilsUnseen && !deliversAll ? [100] : [], name)
                            }

                            // And what follows from it.
                            let locks = [.unexpected, .unknown].contains(run.verdict)
                            XCTAssertEqual(bench.state.isLocked, locks, name)
                            let memory = BluetoothStore(directory: bench.folder.url).load()
                            XCTAssertEqual(memory.isLocked, locks, name)
                            XCTAssertNil(memory.running, name)
                            XCTAssertEqual(try bench.journal().last?["verdict"] as? String, run.verdict.rawValue, name)
                            let count = world.writes.count
                            XCTAssertNotNil(bench.run(experiment), "nothing is gathered any more: \(name)")
                            XCTAssertEqual(world.writes.count, count, name)

                            // The read over the receiver finds what the keyboard holds, whatever the verdict was.
                            world.isSilent = false
                            bench.switchTo(.receiver)
                            let held = overBluetooth(world.block)
                            let kind: BluetoothRun.Check.Kind = held == intended ? .asIntended : held == before ? .asBefore : .other
                            XCTAssertEqual(bench.last(experiment)?.check?.kind, kind, name)
                            if kind == .other { XCTAssertTrue(bench.state.isLocked, name) }
                            XCTAssertEqual(bench.state.isLocked, locks || kind == .other, name)
                            kinds[kind, default: 0] += 1
                            verdicts[run.verdict, default: 0] += 1
                            cases += 1
                        }
                    }
                }
            }
        }
        XCTAssertEqual(cases, 2 * 7 * 2 * (1 + 6 * 10))
        XCTAssertEqual(Set(verdicts.keys), Set(BluetoothVerdict.allCases), "each came up: \(verdicts)")
        XCTAssertEqual(Set(kinds.keys), Set(BluetoothRun.Check.Kind.allCases), "each came up: \(kinds)")
    }

    func testTheVerdictOfEachModel() throws {
        for (firmware, b1, b2) in [
            (.appliesAtTheLast, .nothingWrongSeen, .applied), (.storesAtOnce, .nothingWrongSeen, .applied), (.ignores, .nothingWrongSeen, .notApplied),
            (.spoils, .unexpected, .unexpected), (.spoilsUnseen, .nothingWrongSeen, .applied), (.fallsSilent, .unknown, .unknown),
            (.goesBack, .nothingWrongSeen, .unexpected),
        ] as [(FakeBluetooth.Firmware, BluetoothVerdict, BluetoothVerdict)] {
            for (experiment, expected) in [(BluetoothExperiment.b1, b1), (.b2, b2)] {
                let bench = try experiment == .b1 ? ready() : readyForB2()
                bench.world.firmware = firmware
                XCTAssertNil(bench.run(experiment))
                XCTAssertEqual(bench.last(experiment)?.verdict, expected, "\(experiment) \(firmware)")
            }
        }
        // The last answer is lost and all is well otherwise.
        let unclear = try ready { $0.echo = { $0 == 9 ? .none : .same } }
        XCTAssertNil(unclear.run(.b1))
        XCTAssertEqual(unclear.last(.b1)?.verdict, .unclear)
        XCTAssertFalse(unclear.state.isLocked)
        unclear.switchTo(.receiver)
        XCTAssertEqual(unclear.last(.b1)?.check?.kind, .asIntended)
        XCTAssertEqual(unclear.state.steps[1].refusal?.code, "not_on_bluetooth")
        try unclear.gather()
        XCTAssertEqual(unclear.state.steps.map(\.refusal?.code), [nil, "bluetooth_not_yet"], "B1 may be run again, and B2 stays closed")
        // B2 was confirmed, and packet 0 shows the old effect once more after the new one.
        XCTAssertEqual(verdict(sent: 10, [["new"], ["old"]]), .unexpected)
        XCTAssertEqual(verdict(sent: 10, [["old"], ["new"], ["new"]]), .applied)
        XCTAssertEqual(verdict(sent: 9, [["old"], ["new"]]), .unexpected)
        // Something wrong counts also where too little came to tell the rest.
        let before = overBluetooth(Fixture.real.bytes)
        for count in [5, 10] {
            XCTAssertEqual(
                BluetoothExperiment.b1.verdict(before: before, intended: before, sent: Array(0..<count), isEchoed: true, reads: [[.init(index: 5, payload: "00")]]),
                .unexpected)
        }
    }

    /// Of B2, with every packet confirmed; each read brings packet 0, old or new, and packet 1.
    private func verdict(sent: Int, _ reads: [[String]]) -> BluetoothVerdict {
        let before = overBluetooth(Fixture.real.bytes)
        var after = before
        after[10] = 3
        return BluetoothExperiment.b2.verdict(
            before: before, intended: after, sent: Array(0..<sent), isEchoed: true,
            reads: reads.map { $0.map { .init(index: 0, payload: ReceiverBlock.hex(Array(($0 == "new" ? after : before)[0..<14]))) }
                + [.init(index: 1, payload: ReceiverBlock.hex(Array(before[14..<28])))] })
    }

    // MARK: The lock

    func testTheLockStaysAndTheCableAndTheReceiverAreNotTouched() throws {
        let bench = try ready { $0.firmware = .spoils }
        XCTAssertNil(bench.run(.b1))
        XCTAssertEqual(bench.last(.b1)?.verdict, .unexpected)
        XCTAssertTrue(bench.state.isLocked)
        try bench.monitor.setBluetoothWrites(false)
        try bench.monitor.setBluetoothWrites(true)
        try bench.gather()
        XCTAssertEqual(bench.problems, [])
        XCTAssertEqual(bench.run(.b1), "bluetooth_locked")
        XCTAssertEqual(bench.run(.b2), "bluetooth_locked")
        let again = try BluetoothBench(reusing: bench.folder)
        try again.gather()
        XCTAssertTrue(again.state.isLocked)
        XCTAssertEqual(again.last(.b1)?.verdict, .unexpected)
        XCTAssertEqual(again.run(.b1), "bluetooth_locked")
        XCTAssertEqual(again.world.writes, [])
        XCTAssertEqual(bench.world.writes.count, 10)
        XCTAssertEqual(try bench.store.load().experiments?.receiverWrites, true)
    }

    func testAFileThatMayHideABadEndLocks() throws {
        for (text, isLocked) in [
            ("", true), ("{", true), ("[]", true), (#"{"runs":[]}"#, true), (#"{"isLocked":false,"runs":[{}]}"#, true),
            (#"{"isLocked":true,"runs":[]}"#, true), (#"{"isLocked":false,"running":"B1","runs":[]}"#, true), (#"{"isLocked":false,"runs":[]}"#, false),
        ] {
            let folder = try TemporaryFolder()
            try Data(text.utf8).write(to: folder.url.appendingPathComponent("bluetooth-write.json"))
            XCTAssertEqual(BluetoothStore(directory: folder.url).load().isLocked, isLocked, text)
        }
        XCTAssertEqual(BluetoothStore(directory: try TemporaryFolder().url).load(), BluetoothMemory())
    }

    /// The app is killed in the middle: the mark is in the file from before the first packet.
    func testTheMarkIsThereBeforeTheFirstPacket() throws {
        let bench = try ready()
        var marks: [String?] = [], phases: [[String]] = []
        bench.world.onWrite = { _ in
            let data = try? Data(contentsOf: bench.folder.url.appendingPathComponent("bluetooth-write.json"))
            marks.append(data.flatMap { try? JSONDecoder().decode(BluetoothMemory.self, from: $0) }?.running)
            phases.append((try? bench.journal().compactMap { $0["phase"] as? String }) ?? [])
        }
        XCTAssertNil(bench.run(.b1))
        XCTAssertEqual(marks, Array(repeating: "B1", count: 10))
        XCTAssertEqual(phases, Array(repeating: ["started"], count: 10))
        XCTAssertNil(BluetoothStore(directory: bench.folder.url).load().running)
    }

    /// After the write packets 2, 3, 4, 6 and 7 stay out of all fifteen reads, as they do more often than
    /// not. The read over the receiver finds the damage, wherever it is, and that is the end.
    func testDamageThatBluetoothDoesNotShowLocksWithTheWholeRead() throws {
        for (experiment, good) in [(BluetoothExperiment.b1, BluetoothVerdict.nothingWrongSeen), (.b2, .applied)] {
            for offset in [30, 45, 60, 88, 100] { // in packets 2, 3, 4, 6 and 7
                let name = "\(experiment) \(offset)"
                let bench = try experiment == .b1 ? ready() : readyForB2()
                bench.world.arrives = FakeBluetooth.common
                bench.world.spoiled = offset
                XCTAssertNil(bench.run(experiment), name)
                XCTAssertEqual(bench.last(experiment)?.verdict, good, name)
                XCTAssertFalse(bench.state.isLocked, name)
                bench.switchTo(.receiver)
                let check = try XCTUnwrap(bench.last(experiment)?.check, name)
                XCTAssertEqual(check.kind, .other, name)
                XCTAssertEqual(check.changes.map(\.offset), [offset], name)
                XCTAssertTrue(bench.state.isLocked, name)
                XCTAssertFalse(bench.state.isUnsaved, name)
                XCTAssertTrue(BluetoothStore(directory: bench.folder.url).load().isLocked, name)
                // The damaged read would make a block that holds together. It is not written.
                bench.world.arrives = { _ in Array(0..<10) }
                bench.switchTo(.bluetooth)
                try bench.census()
                XCTAssertEqual(bench.problems, [], name)
                let count = bench.world.writes.count
                for one in BluetoothExperiment.allCases { XCTAssertEqual(bench.run(one, shown: bench.state.block), "bluetooth_locked", name) }
                XCTAssertEqual(bench.world.writes.count, count, name)
            }
        }
    }

    /// Damage by a write that stopped before the last packet, whose verdict is harmless.
    func testAWriteThatStoppedEarlyIsCheckedAsWell() throws {
        for echo in [FakeBluetooth.Echo.refusal, .none, .silence] {
            let bench = try ready()
            bench.world.arrives = FakeBluetooth.common
            bench.world.echo = { $0 == 4 ? echo : .same }
            bench.world.onWrite = { [world = bench.world] in if $0 == 5 { world.block[60] ^= 1 } }
            XCTAssertNil(bench.run(.b1))
            XCTAssertEqual(bench.last(.b1)?.packets.count, 5)
            XCTAssertEqual(bench.last(.b1)?.verdict, echo == .silence ? .silentEarly : .notConfirmed)
            XCTAssertFalse(bench.state.isLocked)
            bench.world.isSilent = false
            bench.switchTo(.receiver)
            XCTAssertEqual(bench.last(.b1)?.check?.changes.map(\.offset), [60])
            XCTAssertTrue(bench.state.isLocked, "\(echo)")
        }
    }

    /// What the write explains does not lock: all as intended, or all as before.
    func testAWholeReadThatTheWriteExplainsDoesNotLock() throws {
        // As intended.
        let good = try ready()
        XCTAssertNil(good.run(.b1))
        good.switchTo(.receiver)
        XCTAssertEqual(good.last(.b1)?.check, .init(readAt: try XCTUnwrap(good.last(.b1)?.check?.readAt), kind: .asIntended, changes: []))
        // That stands: what is changed by hand afterwards is not held against it.
        good.world.block[10] = 3
        try good.gather()
        XCTAssertEqual(good.last(.b1)?.check?.kind, .asIntended)
        XCTAssertFalse(good.state.isLocked)
        XCTAssertNil(good.run(.b2))
        good.switchTo(.receiver)
        XCTAssertEqual(good.last(.b2)?.check?.kind, .asIntended)

        // As before B2: confirmed and not taken; the last packet lost; stopped early.
        for (verdict, change) in [
            (.notApplied, { $0.firmware = .ignores }), (.unclear, { $0.echo = { $0 == 9 ? .lost : .same } }), (.notConfirmed, { $0.echo = { $0 == 4 ? .refusal : .same } }),
        ] as [(BluetoothVerdict, (FakeBluetooth) -> Void)] {
            let bench = try readyForB2()
            change(bench.world)
            XCTAssertNil(bench.run(.b2))
            XCTAssertEqual(bench.last(.b2)?.verdict, verdict)
            bench.switchTo(.receiver)
            XCTAssertEqual(bench.last(.b2)?.check?.kind, .asBefore, "\(verdict)")
            XCTAssertEqual(bench.last(.b2)?.check?.changes.map(\.offset), [10], "\(verdict)")
            XCTAssertFalse(bench.state.isLocked, "\(verdict)")
            // Looked at once: a later change by hand is not the write's.
            bench.world.block[60] ^= 1
            try bench.gather()
            XCTAssertFalse(bench.state.isLocked, "\(verdict)")
        }

        // B1 stopped early, and nothing happened: that is as intended, and still no B1 that went well.
        let early = try ready { $0.echo = { $0 == 4 ? .lost : .same } }
        XCTAssertNil(early.run(.b1))
        try early.gather()
        XCTAssertEqual(early.last(.b1)?.check?.kind, .asIntended)
        XCTAssertEqual(early.state.steps.map(\.refusal?.code), [nil, "bluetooth_not_yet"])
    }

    /// A setting changed by hand before the read over the receiver cannot be told from damage. The page says so.
    func testAChangeByHandBeforeTheCheckLocks() throws {
        let bench = try ready()
        XCTAssertNil(bench.run(.b1))
        bench.world.block[10] = 3
        bench.switchTo(.receiver)
        XCTAssertEqual(bench.last(.b1)?.check?.kind, .other)
        XCTAssertTrue(bench.state.isLocked)
    }

    /// A run whose block cannot be read back from the file has nothing to be held against.
    func testAStoredRunThatCannotBeComparedLocks() throws {
        let bench = try ready()
        XCTAssertNil(bench.run(.b1))
        let url = bench.folder.url.appendingPathComponent("bluetooth-write.json")
        var file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var runs = try XCTUnwrap(file["runs"] as? [[String: Any]])
        runs[0]["block"] = "00"
        file["runs"] = runs
        try JSONSerialization.data(withJSONObject: file).write(to: url)
        let again = try BluetoothBench(reusing: bench.folder)
        XCTAssertFalse(again.state.isLocked, "control: the file is read")
        XCTAssertEqual(again.last(.b1)?.verdict, .nothingWrongSeen)
        again.switchTo(.receiver)
        XCTAssertTrue(again.state.isLocked)
    }

    /// The outcome counts also when it cannot be saved, and nothing more is written.
    func testAnOutcomeThatCannotBeSavedStopsEverything() throws {
        for spoiled in [60, nil] {
            let bench = try ready()
            bench.world.arrives = FakeBluetooth.common
            bench.world.spoiled = spoiled
            XCTAssertNil(bench.run(.b1))
            XCTAssertFalse(bench.state.isUnsaved)
            try bench.damageTheStore()
            bench.world.arrives = { _ in Array(0..<10) }
            try bench.gather()
            XCTAssertEqual(bench.problems, [])
            XCTAssertTrue(bench.state.isUnsaved)
            XCTAssertEqual(bench.state.isLocked, spoiled != nil)
            XCTAssertEqual(bench.run(.b1), spoiled == nil ? "bluetooth_not_saved" : "bluetooth_locked")
            XCTAssertEqual(bench.run(.b2), spoiled == nil ? "bluetooth_not_saved" : "bluetooth_locked")
            XCTAssertEqual(bench.world.writes.count, 10)
        }
        // The same with the outcome of the run itself.
        let bench = try ready()
        bench.world.onWrite = { if $0 == 10 { try? bench.damageTheStore() } }
        XCTAssertNil(bench.run(.b1))
        XCTAssertTrue(bench.state.isUnsaved)
        XCTAssertEqual(bench.last(.b1)?.verdict, .nothingWrongSeen)
    }

    /// macOS did not take the first packet: nothing more goes out, and the run says why.
    func testASendThatMacOSRefusesIsTold() throws {
        let bench = try ready { $0.sendStatus = { $0 == 0 ? -536870212 : 0 } }
        XCTAssertNil(bench.run(.b1))
        let run = try XCTUnwrap(bench.last(.b1))
        XCTAssertEqual(run.packets.map(\.sendStatus), [-536870212])
        XCTAssertEqual(run.packets.map(\.isEchoed), [false])
        XCTAssertEqual(run.verdict, .notConfirmed)
        XCTAssertEqual(bench.world.writes.count, 1)
        XCTAssertFalse(bench.state.isLocked)
        let packets = try XCTUnwrap(bench.journal().last?["packets"] as? [[String: Any]])
        XCTAssertEqual(packets.map { $0["sendStatus"] as? Int }, [-536870212])
    }

    // MARK: The page looks while it writes

    /// The backups are read without holding up the writer, once for a look, and not at all during a write.
    func testALookAtTheStateDoesNotHoldUpTheWriter() throws {
        final class Count: @unchecked Sendable { var looks = 0, during = 0, waited = 0 }
        let count = Count()
        let bench = try readyForB2()
        let desk = bench.desk.bluetooth, isBackedUp = desk.hasWayBack
        desk.hasWayBack = {
            count.looks += 1
            // Another thread notes something meanwhile, as the writer does between a packet and its echo.
            let isDone = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                desk.observe(.started, at: Date())
                isDone.signal()
            }
            if isDone.wait(timeout: .now() + 2) == .timedOut { count.waited += 1 }
            return isBackedUp()
        }
        XCTAssertEqual(bench.state.steps.map(\.isEnabled), [true, true])
        XCTAssertEqual([count.looks, count.waited], [1, 0])
        let shown = try XCTUnwrap(bench.state.steps[0].block)
        bench.world.onConfigRead = { _ in
            let looks = count.looks
            let state = bench.state
            XCTAssertEqual(state.steps.map(\.isEnabled), [false, false])
            XCTAssertEqual(state.steps.compactMap(\.refusal), [])
            count.during += count.looks - looks
        }
        bench.world.onWrite = bench.world.onConfigRead
        count.looks = 0
        XCTAssertNil(bench.run(.b1, shown: shown))
        XCTAssertEqual([count.looks, count.during, count.waited], [1, 0, 0], "once, before the keyboard is opened")
    }

    // MARK: The block

    func testWhatSpeaksAgainstABlock() throws {
        func problems(_ change: (BluetoothBench) throws -> Void) throws -> [String] {
            let bench = try BluetoothBench()
            try change(bench)
            XCTAssertNil(bench.state.block)
            let count = bench.world.writes.count
            XCTAssertEqual(bench.run(.b1), "bluetooth_not_gathered")
            XCTAssertEqual(bench.world.writes.count, count)
            XCTAssertEqual(bench.world.writerOpened, 0)
            return bench.problems
        }
        XCTAssertEqual(try problems { $0.switchTo(.bluetooth) }, ["no_reads", "receiver_never"])
        XCTAssertEqual(try problems { $0.switchTo(.bluetooth); try $0.census() }, ["receiver_never"])
        XCTAssertEqual(try problems { $0.switchTo(.receiver); $0.switchTo(.bluetooth) }, ["no_reads"])
        XCTAssertEqual(try problems { $0.world.arrives = { _ in [0, 1, 5, 7, 9] }; try $0.gather() }, ["missing 2 4 6 8"], "3 may be carried and the others not")
        XCTAssertEqual(try problems { bench in
            bench.world.onConfigRead = { if $0 == 20 { bench.world.block[75] ^= 1 } }
            try bench.gather()
        }, ["unsteady 5", "differs 5"])
        XCTAssertEqual(try problems { bench in
            bench.switchTo(.receiver)
            bench.world.block[30] ^= 1
            bench.switchTo(.bluetooth)
            try bench.census()
        }, ["differs 2"])
        XCTAssertEqual(try problems { bench in // Packet 7 did come, and is not what the receiver read.
            bench.world.deliversAll = true
            bench.switchTo(.receiver)
            bench.world.block[100] ^= 1
            bench.switchTo(.bluetooth)
            try bench.census()
        }, ["differs 7"])
        XCTAssertEqual(try problems { $0.world.bluetoothFlag = 0; try $0.gather() }, ["link_flag 1"])
        XCTAssertEqual(try problems { bench in
            bench.switchTo(.receiver)
            bench.switchTo(.wired)
            bench.switchTo(.bluetooth)
            try bench.census()
        }, ["receiver_cable"])
        XCTAssertEqual(try problems { bench in
            bench.switchTo(.receiver)
            bench.monitor.setVisible(false)
            bench.world.time += 60
            bench.monitor.setVisible(true)
            bench.switchTo(.bluetooth)
            try bench.census()
        }, ["receiver_unwatched"])
        XCTAssertEqual(try problems { bench in
            bench.switchTo(.receiver)
            bench.switchTo(.bluetooth)
            bench.pass(3601)
            try bench.census()
        }, ["receiver_old"])
        XCTAssertEqual(try problems { try $0.gather(); $0.world.lastKeyAt = $0.world.time }, ["keys_used"])
        XCTAssertEqual(try problems { try $0.gather(); $0.switchTo(.bluetooth) }, ["reconnected"])
        XCTAssertEqual(try problems { try $0.gather(); $0.pass(901) }, ["no_reads"])
    }

    /// One sighting is enough, the packets that came are taken as Bluetooth's, and a second census adds to the first.
    func testWhatIsGathered() throws {
        let bench = try BluetoothBench()
        bench.world.deliversAll = true
        bench.switchTo(.receiver)
        bench.switchTo(.bluetooth)
        let first = bench.world.bluetoothReads + 1
        bench.world.arrives = { $0 == first ? Array(0..<10) : [0, 1] }
        try bench.census()
        XCTAssertEqual(bench.state.packets.map(\.seen), [40, 40, 1, 1, 1, 1, 1, 1, 1, 1])
        XCTAssertEqual(bench.state.packets.map(\.origin), Array(repeating: "bluetooth", count: 10))
        try bench.census()
        XCTAssertEqual(bench.state.reads, 80)
        // Reconnected between two censuses, and no look saw it.
        bench.world.connectionID = 8
        try bench.census()
        XCTAssertEqual(bench.state.reads, 40)
        // A key between two censuses, too, starts it over.
        bench.world.lastKeyAt = bench.world.time
        bench.world.time += 2
        try bench.census()
        XCTAssertEqual(bench.state.reads, 40)
        bench.world.connectionID = nil
        try bench.census()
        XCTAssertEqual(bench.state.reads, 0)
    }

    /// Whatever may hide a disconnection ends what was gathered.
    func testWhatEndsTheGathering() throws {
        for (name, act) in [
            ("not opened for the write", { bench in
                bench.world.openFailure = .noDevice
                XCTAssertEqual(bench.run(.b1), "bluetooth_not_opened")
            }),
            ("not opened for a census", { bench in
                bench.world.openFailure = .noDevice
                try bench.census()
            }),
            ("no permission", { bench in
                bench.world.permission = .denied
                bench.world.lastKeyAt = 0
                XCTAssertEqual(bench.run(.b1), "bluetooth_no_access")
            }),
        ] as [(String, (BluetoothBench) throws -> Void)] {
            let bench = try ready()
            try act(bench)
            XCTAssertEqual(bench.problems, ["reconnected"], name)
            XCTAssertEqual(bench.state.reads, 0, name)
        }
    }

    /// Both clocks count: the one stops while the Mac sleeps, and the other can be set back.
    func testAges() {
        func moment(_ date: Double, _ uptime: Double) -> Moment { Moment(date: Date(timeIntervalSince1970: date), uptime: uptime) }
        XCTAssertEqual(moment(150, 20).seconds(since: moment(100, 10)), 50)
        XCTAssertEqual(moment(110, 60).seconds(since: moment(100, 10)), 50)
        XCTAssertEqual(moment(99, 60).seconds(since: moment(100, 10)), .infinity)
        XCTAssertEqual(moment(150, 9).seconds(since: moment(100, 10)), .infinity)
    }

    // MARK: Before the first packet

    func testRefusalsSendNothing() throws {
        func refusal(_ experiment: BluetoothExperiment = .b1, shown: String? = nil, isOn: Bool = true, hasBackup: Bool = true, _ change: (BluetoothBench) throws -> Void) throws -> String? {
            let bench = try BluetoothBench(isOn: isOn, hasBackup: hasBackup)
            try bench.gather()
            try change(bench)
            let answer = bench.run(experiment, shown: shown)
            XCTAssertEqual(bench.world.writes, [])
            XCTAssertNil(bench.last(.b1))
            XCTAssertFalse(bench.state.isLocked)
            XCTAssertNil(BluetoothStore(directory: bench.folder.url).load().running)
            return answer
        }
        XCTAssertEqual(try refusal(isOn: false) { _ in }, "bluetooth_writes_off")
        XCTAssertEqual(try refusal(hasBackup: false) { _ in }, "bluetooth_no_backup")
        XCTAssertEqual(try refusal { $0.world.place = .receiver }, "not_on_bluetooth")
        XCTAssertEqual(try refusal { $0.world.place = .wired }, "not_on_bluetooth")
        XCTAssertEqual(try refusal { $0.world.permission = .denied }, "bluetooth_no_access")
        XCTAssertEqual(try refusal(shown: "00") { _ in }, "bluetooth_not_as_shown")
        XCTAssertEqual(try refusal(.b2) { _ in }, "bluetooth_not_yet")
        XCTAssertEqual(try refusal { $0.world.openFailure = .noDevice }, "bluetooth_not_opened")
        XCTAssertEqual(try refusal { $0.world.connectionID = 9 }, "bluetooth_reconnected")
        XCTAssertEqual(try refusal { $0.world.isSilent = true }, "bluetooth_not_answering")
        XCTAssertEqual(try refusal { $0.world.arrives = { _ in [0, 5, 8] } }, "bluetooth_not_answering")
        XCTAssertEqual(try refusal { $0.world.block[72] ^= 1 }, "bluetooth_changed")
        XCTAssertEqual(try refusal { bench in // Changed for one read of the five.
            let last = bench.world.bluetoothReads + 5
            bench.world.onConfigRead = { if $0 == last { bench.world.block[10] ^= 1 } }
        }, "bluetooth_changed")
        XCTAssertEqual(try refusal { bench in // A key during the reads right before.
            let third = bench.world.bluetoothReads + 3
            bench.world.onConfigRead = { if $0 == third { bench.world.lastKeyAt = bench.world.time } }
        }, "bluetooth_keys_in_use")
        XCTAssertEqual(try refusal { bench in
            let last = bench.world.bluetoothReads + 5
            bench.world.onConfigRead = { if $0 == last { bench.world.isKeyHeld = true } }
        }, "bluetooth_keys_in_use")
        XCTAssertEqual(try refusal { bench in
            try FileManager.default.createDirectory(at: bench.folder.url.appendingPathComponent("wireless-writes.jsonl"), withIntermediateDirectories: false)
        }, "bluetooth_no_journal")
        XCTAssertEqual(try refusal { bench in
            // The journal can be written and the mark cannot. The folder in the way is taken for a file that cannot be read.
            try FileManager.default.createDirectory(at: bench.folder.url.appendingPathComponent("bluetooth-write.json/a"), withIntermediateDirectories: true)
            XCTAssertEqual(bench.run(.b1), "bluetooth_no_journal")
            try FileManager.default.removeItem(at: bench.folder.url.appendingPathComponent("bluetooth-write.json"))
            XCTAssertEqual(try bench.journal().map { $0["phase"] as? String }, ["started", "ended"])
            XCTAssertNil(try bench.journal().last?["verdict"])
            try bench.store.update { $0.experiments = Experiments(receiverWrites: true, bluetoothLighting: true, showLab: true) }
            try bench.monitor.setBluetoothWrites(false)
        }, "bluetooth_writes_off")
    }

    func testB2IsRefusedInGameMode() throws {
        let bench = try ready()
        XCTAssertNil(bench.run(.b1))
        bench.switchTo(.receiver)
        bench.world.block[10] = 18
        try bench.gather()
        XCTAssertEqual(bench.state.steps.map(\.refusal?.code), [nil, "bluetooth_game_mode"])
        XCTAssertEqual(bench.run(.b2), "bluetooth_game_mode")
        XCTAssertEqual(bench.world.writes.count, 10)
    }

    /// A key held in the middle: no packet goes out until it is let go, and none at all if it is not.
    func testNoPacketGoesOutWhileAKeyIsHeld() throws {
        let held = try ready()
        held.world.onWrite = { if $0 == 4 { held.world.isKeyHeld = true } }
        XCTAssertNil(held.run(.b1))
        XCTAssertEqual(held.world.indexes, [0, 1, 2, 3])
        XCTAssertEqual(held.last(.b1)?.verdict, .silentEarly, "no read goes out either")
        XCTAssertFalse(held.state.isLocked)
    }

    /// A key at the last moment, after the reads were compared and the journal begun.
    func testAKeyRightBeforeTheFirstPacketStopsIt() throws {
        let late = try ready()
        late.world.onNote = { [world = late.world] in if case .bluetoothWriteStarted = $0 { world.lastKeyAt = world.time } }
        XCTAssertEqual(late.run(.b1), "bluetooth_keys_in_use")
        XCTAssertEqual(late.world.writes, [])
        XCTAssertEqual(try late.journal().map { $0["phase"] as? String }, ["started", "ended"])
        XCTAssertNil(BluetoothStore(directory: late.folder.url).load().running)
        // Seen already when the reads are done: not even the journal has it.
        let early = try ready()
        let third = early.world.bluetoothReads + 3
        early.world.onConfigRead = { [world = early.world] in if $0 == third { world.lastKeyAt = world.time } }
        XCTAssertEqual(early.run(.b1), "bluetooth_keys_in_use")
        XCTAssertEqual(try early.journal().count, 0)
    }

    /// A write over the receiver whose outcome is not known leaves nothing to carry.
    func testAWriteOverTheReceiverEndsWhatItRead() throws {
        let bench = try ReceiverBench()
        bench.pass(5)
        XCTAssertFalse(bench.monitor.labState().bluetooth.problems.contains { $0.kind.rawValue.hasPrefix("receiver") }, "control")
        bench.world.onWrite = { [world = bench.world] in if $0 == 10 { world.isAsleep = true } }
        XCTAssertNotNil(bench.perform(.lighting(.init(effectId: 10))))
        XCTAssertEqual(bench.monitor.labState().bluetooth.problems.map(\.kind), [.noReads, .receiverWritten])
    }

    /// A run that sent nothing costs what was gathered at most, and not the read over the receiver,
    /// however long the reads before it took.
    func testARefusalKeepsTheReadOverTheReceiver() throws {
        func after(_ change: (FakeBluetooth) -> Void) throws -> (code: String?, seconds: TimeInterval, problems: [String]) {
            let bench = try ready()
            let start = bench.world.time
            change(bench.world)
            let code = bench.run(.b1)
            let seconds = bench.world.time - start
            XCTAssertEqual(bench.world.writes, [])
            if bench.world.isKeyHeld { (bench.world.isKeyHeld, bench.world.lastKeyAt) = (false, bench.world.time) }
            bench.pass(2)
            return (code, seconds, bench.problems)
        }
        let silent = try after { $0.isSilent = true }
        XCTAssertEqual(silent.code, "bluetooth_not_answering")
        XCTAssertGreaterThan(silent.seconds, BluetoothDesk.longestGap, "control: longer than it may go without a look")
        XCTAssertEqual(silent.problems, [])
        let held = try after { world in
            let last = world.bluetoothReads + 4
            world.onConfigRead = { if $0 == last { world.isKeyHeld = true } }
        }
        XCTAssertEqual(held.code, "bluetooth_keys_in_use")
        XCTAssertGreaterThan(held.seconds, BluetoothDesk.longestGap)
        XCTAssertEqual(held.problems, ["keys_used"])
        // The cable came in meanwhile, or the keyboard was gone: that time was not watched.
        for (place, problems) in [(WirelessPresence.wired, "receiver_cable"), (.absent, "receiver_unwatched"), (.receiver, "receiver_unwatched")] {
            let bench = try ready()
            bench.world.isSilent = true
            let last = bench.world.requests.count + 5
            bench.world.onNote = { [world = bench.world] _ in if world.requests.count == last { world.place = place } }
            XCTAssertEqual(bench.run(.b1), "bluetooth_not_answering")
            XCTAssertEqual(bench.problems, ["reconnected", problems])
        }
        // Nor was it when the Mac slept, or nobody held the keyboard open.
        for (date, uptime, wasHeld, first, problems) in [
            (6.0, 6.0, true, .bluetooth, []), (60, 6, true, .bluetooth, ["receiver_unwatched"]), (6, 6, false, .bluetooth, ["receiver_unwatched"]),
            (6, 6, true, .receiver, ["reconnected", "receiver_unwatched"]),
        ] as [(Double, Double, Bool, WirelessPresence, [String])] {
            let bench = try ready()
            let now = bench.world.time
            bench.desk.bluetooth.hasLooked(first, at: Moment(date: Date(timeIntervalSince1970: now), uptime: now))
            bench.desk.bluetooth.hasLooked(.bluetooth, at: Moment(date: Date(timeIntervalSince1970: now + date), uptime: now + uptime), wasHeld: wasHeld)
            XCTAssertEqual(bench.problems, problems)
        }
    }

    /// Nothing else may change with the effect, whatever the edit does, and only to one there is.
    func testTheTargetTakesTheEffectAlone() throws {
        let bench = try ready()
        let block = try bench.desk.bluetooth.target(
            for: .b1, shown: try XCTUnwrap(bench.state.steps[0].block),
            BluetoothSituation(presence: .bluetooth, access: .granted, now: Moment(date: Date(timeIntervalSince1970: bench.world.time), uptime: bench.world.time), lastKeyAt: 0)
        ).block
        var taken: [Int] = []
        for effect in 0...255 {
            if let target = try? BluetoothTarget(block, effect: { var bytes = $0; bytes[10] = UInt8(effect); return bytes }) {
                taken.append(effect)
                XCTAssertEqual(target.intended, [ByteChange(offset: 10, before: block.bytes[10], after: UInt8(effect))])
            }
        }
        XCTAssertEqual(taken, [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 15, 16, 17].filter { $0 != block.bytes[10] })
        for edit in [
            { $0 }, { bytes in var bytes = bytes; bytes[9] ^= 1; return bytes }, { bytes in var bytes = bytes; bytes[10] = 3; bytes[14] = 1; return bytes },
            { $0 + [0] }, { Array($0.dropLast()) },
        ] as [([UInt8]) -> [UInt8]] { XCTAssertThrowsError(try BluetoothTarget(block, effect: edit)) }
    }

    // MARK: Nothing else writes over Bluetooth

    func testTheOtherWritersDoNotWriteOverBluetooth() throws {
        let bench = try ready()
        final class Box: @unchecked Sendable { var codes: [String?] = [] }
        let box = Box()
        for job in [.lighting(.init(effectId: 8)), .experiment(.y1)] as [ReceiverJob] {
            bench.monitor.perform(job) { box.codes.append($0.map { BridgeFailure($0).code }) }
        }
        bench.monitor.queue.sync {}
        XCTAssertEqual(box.codes.count, 2)
        XCTAssertFalse(box.codes.contains(nil))
        XCTAssertEqual(bench.world.writes, [])
        XCTAssertEqual(bench.world.writerOpened, 0)
    }

    // MARK: The switch and the bridge

    func testTheSwitchIsItsOwnAndOnlyForBluetooth() throws {
        let bench = try BluetoothBench(isOn: false)
        bench.switchTo(.receiver)
        XCTAssertThrowsError(try bench.monitor.setBluetoothWrites(true)) { XCTAssertEqual(BridgeFailure($0).code, "not_on_bluetooth") }
        bench.switchTo(.bluetooth)
        try bench.monitor.setBluetoothWrites(true)
        XCTAssertFalse(bench.state.isOn, "the lab, where its switch is, is hidden")
        try bench.monitor.setShowsLab(true)
        XCTAssertTrue(bench.state.isOn)
        XCTAssertEqual(try bench.store.load().experiments, Experiments(receiverWrites: true, bluetoothWrites: true, showLab: true))
        try bench.monitor.setReceiverWrites(false)
        XCTAssertEqual(try bench.store.load().experiments, Experiments(receiverWrites: false, bluetoothWrites: true, showLab: true))
        bench.switchTo(.receiver)
        try bench.monitor.setBluetoothWrites(false)
        XCTAssertEqual(try bench.store.load().experiments, Experiments(showLab: true))
        XCTAssertThrowsError(try ExperimentsSetting(store: nil).setBluetoothWrites(true))
    }

    // MARK: The Lab tab, hidden or shown

    /// A preferences file of 0.14.0 with all three switches on: they keep their values, the lab is hidden,
    /// the lighting is as allowed as before, and the two experiments are refused until it is shown.
    func testThePreferencesOfTheVersionBefore() throws {
        let before = try ready()
        let url = before.folder.url.appendingPathComponent("preferences.json")
        func saved() throws -> NSDictionary? { try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary }
        try Data(#"{"language":"vi","experiments":{"bluetoothLighting":true,"bluetoothWrites":true,"receiverWrites":true}}"#.utf8).write(to: url)
        let old = try saved()
        let bench = try BluetoothBench(reusing: before.folder) // the first launch of this version
        try bench.gather()
        let setting = bench.desk.setting
        XCTAssertEqual(try bench.store.load().experiments, Experiments(receiverWrites: true, bluetoothWrites: true, bluetoothLighting: true, showLab: false))
        XCTAssertEqual([setting.showsLab, setting.allowsReceiverWrites, setting.allowsBluetoothLighting, setting.allowsBluetoothWrites], [false, true, true, false])
        XCTAssertEqual(try saved(), old, "looking changes no file")

        XCTAssertFalse(bench.monitor.labState().isShown)
        XCTAssertEqual(bench.run(.b1), "bluetooth_writes_off")
        XCTAssertEqual(bench.world.writes, [])
        XCTAssertEqual(bench.world.writerOpened, 0)

        try bench.monitor.setShowsLab(true)
        XCTAssertTrue(bench.monitor.labState().isShown)
        XCTAssertEqual(try bench.store.load().experiments, Experiments(receiverWrites: true, bluetoothWrites: true, bluetoothLighting: true, showLab: true))
        XCTAssertEqual(bench.world.writes, [], "showing it sends nothing")
        XCTAssertNil(bench.run(.b1), "control: what was refused is ready otherwise")
        XCTAssertEqual(bench.world.writes.count, 10)
    }

    /// Of every combination: `showLab` alone allows nothing, takes nothing from the lighting, and is
    /// changed without the others; and nothing but `true` is taken for it.
    func testShowingTheLabIsNoConsent() throws {
        for bits in 0..<8 {
            let (receiver, writes, lighting) = (bits & 1 != 0, bits & 2 != 0, bits & 4 != 0)
            let folder = try TemporaryFolder()
            let store = PreferencesStore(directory: folder.url)
            try store.update { $0.experiments = Experiments(receiverWrites: receiver, bluetoothWrites: writes, bluetoothLighting: lighting) }
            let setting = ExperimentsSetting(store: store)
            for isShown in [false, true, false] {
                try setting.setShowsLab(isShown)
                XCTAssertEqual(
                    [setting.showsLab, setting.allowsReceiverWrites, setting.allowsBluetoothLighting, setting.allowsBluetoothWrites],
                    [isShown, receiver, lighting, writes && isShown], "\(bits)")
                XCTAssertEqual(try store.load().experiments, Experiments(receiverWrites: receiver, bluetoothWrites: writes, bluetoothLighting: lighting, showLab: isShown))
            }
        }
        for value in ["1", #""true""#, "null", "{}"] {
            let folder = try TemporaryFolder()
            try Data(#"{"experiments":{"bluetoothWrites":true,"showLab":\#(value)}}"#.utf8).write(to: folder.url.appendingPathComponent("preferences.json"))
            let setting = ExperimentsSetting(store: PreferencesStore(directory: folder.url))
            XCTAssertEqual([setting.showsLab, setting.allowsBluetoothWrites], [false, false], value)
        }
        let check = ExperimentsSetting(store: nil)
        XCTAssertThrowsError(try check.setShowsLab(true))
        XCTAssertFalse(check.showsLab)
    }

    func testThePageRunsThemThroughTheBridge() throws {
        let bench = try ready()
        final class Box: @unchecked Sendable { var replies: [Result<String, BridgeFailure>] = [] }
        let box = Box()
        let service = BridgeService(
            controller: Controller(
                openTransport: { XCTFail("not the cable's business"); throw Hi75Error.deviceNotFound }, listDevices: { [] }, supportDirectory: bench.folder.url),
            access: .full, wireless: bench.monitor, language: LanguageSetting(.vi, store: nil) { _ in },
            setup: SetupSetting(SetupProgress(), store: nil), openSettings: {}, reopen: {})
        let sender = BridgeSender(isMainFrame: true, scheme: "hi75", host: "app", port: 0)
        func call(_ method: String, _ params: [String: Any]) -> Result<String, BridgeFailure>? {
            let answered = expectation(description: method)
            service.submit(["method": method, "params": params], from: sender) { box.replies.append($0); answered.fulfill() }
            wait(for: [answered], timeout: 10)
            return box.replies.last
        }
        guard case .failure(let refusal) = call("labBluetoothRun", ["experiment": "B1", "block": "00"]) else { return XCTFail("taken") }
        XCTAssertEqual(refusal.code, "bluetooth_not_as_shown")
        guard case .success(let json) = call("labBluetoothRun", ["experiment": "B1", "block": try XCTUnwrap(bench.state.steps[0].block)]) else { return XCTFail("refused") }
        let state = try JSONDecoder().decode(LabStateReply.self, from: Data(json.utf8)).bluetooth
        XCTAssertEqual(state.steps.first?.last?.verdict, .nothingWrongSeen)
        guard case .success = call("labSetBluetoothWrites", ["isOn": false]) else { return XCTFail("refused") }
        XCTAssertFalse(bench.state.isOn)
        XCTAssertEqual(bench.world.writes.count, 10)
    }

    func testEveryRefusalSpeaksBothLanguages() {
        let failures = BluetoothRefusal.allCases.map(\.failure)
        XCTAssertEqual(Set(failures.map(\.code)).count, failures.count)
        for (refusal, failure) in zip(BluetoothRefusal.allCases, failures) {
            XCTAssertNotEqual(failure.message.vi, failure.message.en)
            XCTAssertEqual(BridgeFailure(refusal), failure)
        }
    }
}
