import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// Changing the lighting over Bluetooth, from the block the app knows, against made-up keyboards.
final class BluetoothLightingTests: XCTestCase {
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

    /// Read whole over the receiver once, then on Bluetooth.
    private func ready(_ change: (FakeBluetooth) -> Void = { _ in }) throws -> BluetoothBench {
        let bench = try BluetoothBench(isOn: false, isLightingOn: true)
        bench.world.block[10] = 1
        change(bench.world)
        bench.switchTo(.receiver)
        bench.switchTo(.bluetooth)
        return bench
    }

    /// Effect 5: its slot is at 66, in packet 4. Effect 6 is at 68 there, 7 at 70 in packet 5.
    private let effect5 = ReceiverEditing.Lighting(effectId: 5)
    private let bright7 = ReceiverEditing.Lighting(effectId: 7, brightness: 2)
    private let bright5 = ReceiverEditing.Lighting(effectId: 5, brightness: 2)

    // MARK: As hoped

    func testAChangeSendsTheWholeKnownBlockWithTheEdit() throws {
        let bench = try ready()
        XCTAssertEqual(bench.lighting.state, .ready)
        XCTAssertTrue(bench.lighting.isWritable)
        XCTAssertEqual(bench.lighting.known?.source, "receiver")
        XCTAssertEqual(bench.lighting.known?.config.effectId, 1)
        let before = overBluetooth(bench.world.block), reads = bench.world.bluetoothReads
        XCTAssertNil(bench.light(effect5))
        var intended = before
        intended[10] = 5
        XCTAssertEqual(bench.world.writes.map(\.frame), frames(intended))
        XCTAssertEqual(overBluetooth(bench.world.block), intended)
        XCTAssertEqual(bench.lighting.last?.outcome, .applied)
        XCTAssertEqual(bench.lighting.last?.intended, [ByteChange(offset: 10, before: 1, after: 5)])
        XCTAssertEqual(bench.lighting.known?.source, "bluetooth")
        XCTAssertEqual(bench.lighting.known?.config.effectId, 5)
        XCTAssertEqual(bench.known?.bytes, intended)
        XCTAssertEqual(bench.known?.writes, 1)
        XCTAssertEqual(bench.world.bluetoothReads - reads, 3 + 1, "three before the first one, and one that showed it all")

        // At once again: the last read stands in for the one before the write.
        let second = bench.world.bluetoothReads
        XCTAssertNil(bench.light(bright7))
        XCTAssertEqual(bench.lighting.last?.outcome, .applied)
        XCTAssertEqual(bench.world.bluetoothReads - second, 1)
        intended[10] = 7
        intended[70] = 2
        XCTAssertEqual(bench.world.writes.suffix(10).map(\.frame), frames(intended))
        // Later, or after a key, one read is made for it.
        for (effect, hasTyped) in [(8, false), (7, true)] {
            bench.world.time += hasTyped ? 1 : 11
            if hasTyped { bench.world.lastKeyAt = bench.world.time }
            bench.world.time += 2
            let count = bench.world.bluetoothReads
            XCTAssertNil(bench.light(.init(effectId: effect)))
            intended[10] = UInt8(effect)
            XCTAssertEqual(bench.world.bluetoothReads - count, 2)
            XCTAssertEqual(bench.lighting.last?.outcome, .applied)
        }
        XCTAssertEqual(overBluetooth(bench.world.block), intended)
        XCTAssertEqual(try bench.journal().compactMap { $0["kind"] as? String }, Array(repeating: "lighting", count: 8))
        XCTAssertEqual(try bench.journal().last?["verdict"] as? String, "applied")
        XCTAssertEqual(try bench.journal().last?["origins"] as? [String], Array(repeating: "known", count: 10))
    }

    func testNothingIsSentForWhatIsThereAlready() throws {
        let bench = try ready()
        XCTAssertEqual(bench.light(.init(effectId: 1)), "unchanged")
        XCTAssertEqual(bench.world.writes, [])
        XCTAssertEqual(try bench.journal().count, 0)
    }

    /// The touched packet does not come back: up to six reads, and the page can say so.
    func testSentAndNotReadBack() throws {
        let bench = try ready { $0.arrives = FakeBluetooth.common }
        XCTAssertNil(bench.light(bright5))
        XCTAssertEqual(bench.lighting.last?.outcome, .sent)
        XCTAssertEqual(bench.world.bluetoothReads, 1 + 3 + 6)
        XCTAssertEqual(bench.known?.bytes, overBluetooth(bench.world.block))
        XCTAssertEqual(bench.lighting.state, .ready)
        // Where only packets that nearly always come were touched, three are enough.
        let other = try ready { $0.arrives = { _ in [0, 1] } }
        XCTAssertNil(other.light(bright7))
        XCTAssertEqual(other.lighting.last?.outcome, .sent)
        XCTAssertEqual(other.world.bluetoothReads, 1 + 3 + 3)
    }

    func testItSurvivesARestartAReconnectionAndSleep() throws {
        let bench = try ready()
        XCTAssertNil(bench.light(effect5))
        let again = try BluetoothBench(reusing: bench.folder)
        again.world.block = bench.world.block
        again.world.connectionID = 8
        again.world.time = 90_000
        again.switchTo(.bluetooth)
        XCTAssertEqual(again.lighting.state, .ready)
        let reads = again.world.bluetoothReads
        XCTAssertNil(again.light(bright7))
        XCTAssertEqual(again.lighting.last?.outcome, .applied)
        XCTAssertEqual(again.world.bluetoothReads - reads, 3 + 1)
        again.switchTo(.absent)
        again.world.connectionID = 9
        again.switchTo(.bluetooth)
        let later = again.world.bluetoothReads
        XCTAssertNil(again.light(effect5))
        XCTAssertEqual(again.world.bluetoothReads - later, 3 + 1, "a new connection gets three again")
        XCTAssertEqual(again.known?.writes, 3)
        // The same without the app having seen it go.
        again.world.deliversAll = true // one read after the write is enough, however many came before it
        again.world.connectionID = 11
        let last = again.world.bluetoothReads
        XCTAssertNil(again.light(bright5))
        XCTAssertEqual(again.world.bluetoothReads - last, 3 + 1)
    }

    // MARK: Every model, every answer

    func testWhateverHappensTheSendingIsAPrefixAndTheEndIsHonest() throws {
        var outcomes: [BluetoothLightingOutcome: Int] = [:]
        var cases = 0
        for firmware in FakeBluetooth.Firmware.allCases {
            for deliversAll in [false, true] {
                for echo in FakeBluetooth.Echo.allCases {
                    for packet in echo == .same ? [0] : Array(0..<10) {
                        let name = "\(firmware) all:\(deliversAll) \(echo) at \(packet)"
                        let bench = try ready { world in
                            world.firmware = firmware
                            world.arrives = { deliversAll ? Array(0..<10) : FakeBluetooth.common($0) }
                        }
                        let world = bench.world
                        world.echo = { $0 == packet ? echo : .same }
                        let before = overBluetooth(world.block)
                        var intended = before
                        (intended[10], intended[66]) = (5, 2)
                        XCTAssertNil(bench.light(bright5), name)
                        let outcome = try XCTUnwrap(bench.lighting.last?.outcome, name)
                        let count = echo == .same ? 10 : packet + 1
                        XCTAssertEqual(world.writes.map(\.frame), Array(frames(intended).prefix(count)), name)

                        // The app's word against what the keyboard holds, which it cannot see.
                        let held = overBluetooth(world.block)
                        let visible = Set(deliversAll ? Array(0..<10) : [0, 1, 5, 8, 9])
                        func isRight(_ block: [UInt8]) -> Bool { zip(held, block).enumerated().allSatisfy { !visible.contains($0.offset / 14) || $0.element.0 == $0.element.1 } }
                        switch outcome {
                        case .applied, .sent:
                            XCTAssertEqual(count, 10, name)
                            XCTAssertEqual(echo, .same, name)
                            XCTAssertTrue(isRight(intended), name)
                            XCTAssertEqual(bench.known?.bytes, intended, name)
                            XCTAssertEqual(outcome == .applied, deliversAll, name)
                        case .notApplied, .notConfirmed:
                            XCTAssertTrue(isRight(before), name)
                            XCTAssertEqual(outcome == .notApplied, count == 10, name)
                            XCTAssertEqual(bench.known?.bytes, before, name)
                            XCTAssertFalse(bench.lighting.state == .locked || bench.lighting.state == .held, name)
                        case .held:
                            XCTAssertTrue(world.isSilent || packet == 9 && echo != .same, name)
                            XCTAssertEqual(bench.lighting.state, .held, name)
                        case .changed:
                            XCTAssertTrue([.spoils, .goesBack].contains(firmware), name)
                            XCTAssertEqual(bench.lighting.state, .stale, name)
                        case .unexpected: XCTAssertEqual(bench.lighting.state, .locked, name)
                        }
                        let stored = BluetoothStore(directory: bench.folder.url).load()
                        XCTAssertEqual(stored.isLocked, outcome == .unexpected, name)
                        XCTAssertEqual(stored.unclear != nil, outcome == .held, name)
                        XCTAssertNil(stored.running, name)
                        XCTAssertEqual(stored.lighting?.outcome, outcome, name)
                        if [.held, .unexpected, .changed].contains(outcome) {
                            XCTAssertNotNil(bench.light(effect5), name)
                            XCTAssertEqual(world.writes.count, count, name)
                        }

                        // The whole read afterwards settles it.
                        world.isSilent = false
                        bench.switchTo(.receiver)
                        let truth = overBluetooth(world.block)
                        XCTAssertEqual(bench.known?.bytes, truth, "the read is the base from now on: \(name)")
                        let strays = zip(truth, intended).enumerated().filter { $1.0 != $1.1 && !BluetoothKnown.expectedOffsets.contains($0) }.map(\.offset)
                        let end: BluetoothLightingReply.State = outcome == .unexpected || outcome == .held && !strays.isEmpty ? .locked : strays.isEmpty ? .ready : .review
                        XCTAssertEqual(bench.lighting.state, end, name)
                        if end == .review || outcome == .held && end == .locked { XCTAssertEqual(bench.lighting.changes.map(\.offset), strays, name) }
                        outcomes[outcome, default: 0] += 1
                        cases += 1
                    }
                }
            }
        }
        XCTAssertEqual(cases, 7 * 2 * (1 + 6 * 10))
        XCTAssertEqual(Set(outcomes.keys), Set(BluetoothLightingOutcome.allCases), "each came up: \(outcomes)")
    }

    func testTheConnectionDropsAfterEachPacket() throws {
        for packet in 0..<10 {
            let bench = try ready { $0.dropsAfter = packet }
            XCTAssertNil(bench.light(effect5))
            XCTAssertEqual(bench.world.indexes, Array(0...min(packet + 1, 9)), "one more goes out before anyone can know")
            XCTAssertEqual(bench.lighting.last?.outcome, .held, "\(packet)")
            let again = try BluetoothBench(reusing: bench.folder)
            again.world.block = bench.world.block
            again.switchTo(.bluetooth)
            XCTAssertEqual(again.light(effect5), "bluetooth_lighting_held")
            again.switchTo(.receiver)
            XCTAssertEqual(again.lighting.state, .ready)
            again.switchTo(.bluetooth)
            XCTAssertNil(again.light(.init(effectId: 6)))
            XCTAssertEqual(again.world.block[10], 6)
        }
    }

    // MARK: Changed on the keyboard itself

    func testWhatWasChangedOnTheKeyboardStopsItBeforeThePackets() throws {
        for (offset, name) in [(10, "the effect"), (3, "the debounce"), (24, "the sleep timer")] {
            let bench = try ready()
            bench.world.onConfigRead = { if $0 == 2 { bench.world.block[offset] ^= 2 } }
            XCTAssertEqual(bench.light(effect5), "bluetooth_lighting_stale", name)
            XCTAssertEqual(bench.world.writes, [], name)
            XCTAssertEqual(bench.lighting.state, .stale, name)
            XCTAssertEqual(bench.known?.isStale, true, name)
            bench.world.onConfigRead = { _ in }
            bench.world.block[offset] ^= 2
            XCTAssertEqual(bench.light(effect5), "bluetooth_lighting_stale", "it stays so: \(name)")
            bench.switchTo(.receiver)
            bench.switchTo(.bluetooth)
            XCTAssertNil(bench.light(effect5), name)
        }
        // An ordinary read sees it as well, before anyone asks for anything.
        let bench = try ready()
        bench.world.block[10] = 9
        bench.world.lastKeyAt = bench.world.time
        bench.pass(8)
        XCTAssertEqual(bench.lighting.state, .stale)
        XCTAssertEqual(bench.known?.bytes[10], 1, "and nothing of it is put into the block")
        XCTAssertFalse(bench.lighting.isWritable)
    }

    func testNothingGoesOutWithoutPackets0And1OrWithKeysInUse() throws {
        for missing in [0, 1] {
            let bench = try ready { world in world.arrives = { _ in (0..<10).filter { $0 != missing } } }
            let reads = bench.world.bluetoothReads
            XCTAssertEqual(bench.light(effect5), "bluetooth_lighting_not_answering")
            XCTAssertEqual(bench.world.bluetoothReads - reads, 3)
            XCTAssertEqual(bench.world.writes, [])
            XCTAssertEqual(bench.lighting.state, .ready, "still known")
            XCTAssertNotNil(bench.known)
        }
        let held = try ready()
        held.world.isKeyHeld = true
        XCTAssertEqual(held.light(effect5), "bluetooth_lighting_keys_in_use")
        XCTAssertEqual(held.world.writes, [])
        let typed = try ready()
        typed.world.onConfigRead = { if $0 == 4 { typed.world.lastKeyAt = typed.world.time } }
        XCTAssertEqual(typed.light(effect5), "bluetooth_lighting_keys_in_use", "a key between the reads and the packets")
        XCTAssertEqual(typed.world.writes, [])
        XCTAssertNil(BluetoothStore(directory: typed.folder.url).load().running)
    }

    /// Requests and packets never overlap, and no packet goes out while a key is down.
    func testNothingOverlapsAndAKeyHoldsThePackets() throws {
        let bench = try ready()
        XCTAssertNil(bench.light(effect5))
        XCTAssertNil(bench.light(bright5))
        let requests = bench.world.requests.map(\.at)
        for (one, next) in zip(requests, requests.dropFirst()) { XCTAssertGreaterThanOrEqual(next - one, 0.1) }
        let busy = try ready()
        busy.world.onWrite = { if $0 == 3 { busy.world.isKeyHeld = true } }
        XCTAssertNil(busy.light(effect5))
        XCTAssertEqual(busy.world.writes.count, 3)
        XCTAssertEqual(busy.lighting.last?.outcome, .notConfirmed, "all that went out was echoed, and the last packet did not")
        XCTAssertEqual(busy.known?.bytes, overBluetooth(busy.world.block))
        // The same after a packet that got no answer: the keyboard may be gone.
        let gone = try ready { $0.echo = { $0 == 2 ? .none : .same } }
        gone.world.onWrite = { if $0 == 2 { gone.world.lastKeyAt = gone.world.time + 60 } }
        XCTAssertNil(gone.light(effect5))
        XCTAssertEqual(gone.lighting.last?.outcome, .held)
        // And after one that was refused it is not.
        let refused = try ready { $0.echo = { $0 == 2 ? .refusal : .same } }
        refused.world.onWrite = { if $0 == 2 { refused.world.lastKeyAt = refused.world.time + 60 } }
        XCTAssertNil(refused.light(effect5))
        XCTAssertEqual(refused.lighting.last?.outcome, .notConfirmed)
    }

    // MARK: Typing right after a change

    /// `after`: how long the owner goes on typing once the last packet went out.
    private func typing(for after: TimeInterval, _ change: (FakeBluetooth) -> Void = { _ in }) throws -> BluetoothBench {
        let bench = try ready(change)
        bench.world.onWrite = { if $0 == 9 { bench.world.lastKeyAt = bench.world.time + after } }
        return bench
    }

    func testTypingRightAfterAChangeIsNoHold() throws {
        let bench = try typing(for: 60)
        let (reads, start) = (bench.world.bluetoothReads, bench.world.time)
        XCTAssertNil(bench.light(effect5))
        XCTAssertEqual(bench.world.writes.count, 10)
        XCTAssertEqual(bench.world.bluetoothReads - reads, 3, "none after the packets")
        XCTAssertLessThan(bench.world.time - start, 5 + 6, "the reads and packets take less than six seconds; the waiting is five in all")
        XCTAssertEqual(bench.lighting.last?.outcome, .sent)
        XCTAssertEqual(bench.lighting.state, .ready)
        XCTAssertEqual(bench.known?.bytes, overBluetooth(bench.world.block))
        XCTAssertEqual(bench.lighting.known?.config.effectId, 5)
        XCTAssertNotNil(bench.lighting.known?.config.slot, "the page has the new effect's settings at once")
        bench.world.onWrite = { _ in }
        bench.world.time += 70
        XCTAssertNil(bench.light(bright7))
        XCTAssertEqual(bench.lighting.last?.outcome, .applied)
        // Keys that rest in time are waited for.
        let short = try typing(for: 2)
        XCTAssertNil(short.light(effect5))
        XCTAssertEqual(short.lighting.last?.outcome, .applied)
        // Asked once, and then typing again: what was read is right, and is not all.
        let part = try ready { $0.arrives = { _ in [0, 1] } }
        part.world.onConfigRead = { if $0 == 5 { part.world.lastKeyAt = part.world.time + 60 } }
        XCTAssertNil(part.light(bright7))
        XCTAssertEqual(part.lighting.last?.outcome, .sent)
        XCTAssertEqual(part.lighting.state, .ready)
    }

    /// It was confirmed, nobody could look, and it did not take: the reads before the next write see it.
    func testAChangeThatWasSentAndDidNotTakeIsSeenBeforeTheNext() throws {
        let bench = try typing(for: 60) { $0.firmware = .ignores }
        XCTAssertNil(bench.light(effect5))
        XCTAssertEqual(bench.lighting.last?.outcome, .sent)
        bench.world.time += 70
        XCTAssertEqual(bench.light(bright7), "bluetooth_lighting_stale")
        XCTAssertEqual(bench.world.writes.count, 10, "nothing more went out")
        XCTAssertEqual(bench.lighting.state, .stale)
        bench.switchTo(.receiver)
        XCTAssertEqual(bench.lighting.state, .ready)
    }

    /// The real unclear ends stay holds.
    func testARealUnclearEndIsStillAHold() throws {
        for echo in FakeBluetooth.Echo.allCases where echo != .same {
            let bench = try typing(for: 60) { $0.echo = { $0 == 9 ? echo : .same } }
            XCTAssertNil(bench.light(effect5))
            XCTAssertEqual(bench.lighting.last?.outcome, .held, "packet 9: \(echo)")
        }
        let silent = try ready { $0.dropsAfter = 9 }
        XCTAssertNil(silent.light(effect5))
        XCTAssertEqual(silent.lighting.last?.outcome, .held, "asked, and packets 0 and 1 never came")
    }

    // MARK: Changed with Fn while it is read back

    func testWhatIsReadBackIsSplitAsAWholeReadIs() throws {
        for offset in 0..<126 where offset != 14 {
            let bench = try ready { $0.deliversAll = true }
            bench.world.spoiled = offset
            XCTAssertNil(bench.light(effect5))
            let isExpected = BluetoothKnown.expectedOffsets.contains(offset)
            XCTAssertEqual(bench.lighting.last?.outcome, isExpected ? .changed : .unexpected, "\(offset)")
            XCTAssertEqual(bench.lighting.state, isExpected ? .stale : .locked, "\(offset)")
            let writes = bench.world.writes.count
            XCTAssertEqual(bench.light(bright7), isExpected ? "bluetooth_lighting_stale" : "bluetooth_locked")
            XCTAssertEqual(bench.world.writes.count, writes)
            bench.switchTo(.receiver)
            XCTAssertEqual(bench.lighting.state, isExpected ? .ready : .locked, "\(offset)")
        }
    }

    // MARK: The cable

    func testTheCableEndsEachHoldAndNoLock() throws {
        func restore(_ bench: BluetoothBench) {
            bench.switchTo(.wired)
            for offset in [30, 45, 100] { bench.world.block[offset] ^= 0x11 } // a backup from another day
            bench.switchTo(.receiver)
            bench.switchTo(.bluetooth)
        }
        let unclear = try ready { $0.echo = { $0 == 9 ? .none : .same } }
        XCTAssertNil(unclear.light(effect5))
        let review = try ready { $0.arrives = FakeBluetooth.common }
        review.world.spoiled = 100
        XCTAssertNil(review.light(effect5))
        review.switchTo(.receiver)
        review.switchTo(.bluetooth)
        for (bench, state, hold) in [(unclear, BluetoothLightingReply.State.held, "unclear"), (review, .review, "review")] {
            XCTAssertEqual(bench.lighting.state, state)
            bench.world.echo = { _ in .same }
            bench.world.spoiled = nil
            restore(bench)
            XCTAssertEqual(bench.lighting.state, .ready, hold)
            XCTAssertEqual(bench.known?.bytes, overBluetooth(bench.world.block), hold)
            let releases = try bench.journal().filter { $0["kind"] as? String == "released_by_cable" }
            XCTAssertEqual(releases.map { $0["hold"] as? String }, [hold], "once")
            let stored = BluetoothStore(directory: bench.folder.url).load()
            XCTAssertNil(stored.unclear)
            XCTAssertNil(stored.review)
            XCTAssertNil(bench.light(bright7), hold)
        }
        // Without the cable the same bytes after an unclear end lock, and then the cable changes nothing.
        let locked = try ready { $0.echo = { $0 == 9 ? .none : .same } }
        XCTAssertNil(locked.light(effect5))
        locked.world.block[100] ^= 0x11
        locked.switchTo(.receiver)
        XCTAssertEqual(locked.lighting.state, .locked)
        restore(locked)
        XCTAssertEqual(locked.lighting.state, .locked)
        XCTAssertTrue(try locked.journal().allSatisfy { $0["kind"] as? String != "released_by_cable" })
    }

    // MARK: The whole read afterwards

    func testAnUnexplainedReadHoldsUntilTheOwnerSaysSo() throws {
        for offset in [30, 45, 55, 94, 100, 125] {
            let bench = try ready { $0.arrives = FakeBluetooth.common }
            bench.world.spoiled = offset
            XCTAssertNil(bench.light(effect5))
            guard offset / 14 != 8 else { // packet 8 comes over Bluetooth
                XCTAssertEqual(bench.lighting.state, .locked)
                continue
            }
            XCTAssertEqual(bench.lighting.last?.outcome, .applied, "\(offset)")
            let sent = overBluetooth(bench.world.writes.flatMap { $0.frame[5..<5 + Int($0.frame[4])] })
            bench.switchTo(.receiver)
            let change = ByteChange(offset: offset, before: sent[offset], after: sent[offset] ^ 0x10)
            XCTAssertEqual(bench.lighting.state, .review)
            XCTAssertEqual(bench.lighting.changes, [change])
            XCTAssertEqual(bench.state.lighting.changes, [change])
            XCTAssertFalse(bench.state.isLocked)
            let entry = try XCTUnwrap(bench.journal().last)
            XCTAssertEqual(entry["kind"] as? String, "review_needed")
            XCTAssertEqual((entry["changes"] as? [[String: Any]])?.first?["offset"] as? Int, offset)
            bench.switchTo(.bluetooth)
            XCTAssertEqual(bench.light(bright7), "bluetooth_lighting_review")

            let again = try BluetoothBench(reusing: bench.folder)
            again.world.block = bench.world.block
            again.switchTo(.receiver)
            again.switchTo(.bluetooth)
            XCTAssertEqual(again.light(bright7), "bluetooth_lighting_review", "another read does not release it")
            try again.monitor.reviewBluetoothLighting()
            XCTAssertNil(BluetoothStore(directory: bench.folder.url).load().review, "for the next start, too")
            XCTAssertThrowsError(try again.monitor.reviewBluetoothLighting())
            XCTAssertEqual(try again.journal().last?["kind"] as? String, "review_given")
            XCTAssertEqual(again.world.writes, [])
            XCTAssertNil(again.light(bright7))
            var intended = overBluetooth(bench.world.block)
            (intended[10], intended[70]) = (7, 2)
            XCTAssertEqual(again.world.writes.map(\.frame), frames(intended), "from what was read")
        }
    }

    /// A write that did not take was one, too: what is read after it is held against the block as well.
    func testAWriteThatDidNotTakeCountsForTheReadAfterIt() throws {
        let bench = try ready()
        bench.world.sendStatus = { $0 == 0 ? 1 : 0 }
        XCTAssertNil(bench.light(effect5))
        XCTAssertEqual(bench.lighting.last?.outcome, .notConfirmed)
        XCTAssertEqual(bench.known?.writes, 1)
        bench.world.block[100] ^= 0x10
        bench.switchTo(.receiver)
        XCTAssertEqual(bench.lighting.state, .review)
        XCTAssertEqual(bench.lighting.changes.map(\.offset), [100])
    }

    func testWhatTheOwnerMayChangeOnTheKeyboardIsTakenWithoutANotice() throws {
        XCTAssertEqual(BluetoothKnown.expectedOffsets, Set([3, 9, 10, 14, 24, 26, 27] + Array(56...93)))
        for offset in 0..<126 {
            for hasWritten in [true, false] {
                let bench = try ready()
                if hasWritten { XCTAssertNil(bench.light(effect5)) }
                bench.world.block[offset] ^= 1
                bench.switchTo(.receiver)
                let isFine = !hasWritten || BluetoothKnown.expectedOffsets.contains(offset)
                XCTAssertEqual(bench.lighting.state == .review, !isFine, "\(offset) \(hasWritten)")
                XCTAssertEqual(bench.known?.bytes, overBluetooth(bench.world.block))
                XCTAssertEqual(bench.known?.writes, 0)
            }
        }
    }

    // MARK: What a known block may be

    func testTheCableEndsIt() throws {
        let bench = try ready()
        XCTAssertNotNil(bench.known)
        bench.switchTo(.wired)
        XCTAssertNil(bench.known)
        bench.switchTo(.bluetooth)
        XCTAssertEqual(bench.lighting.state, .none)
        XCTAssertEqual(bench.light(effect5), "bluetooth_lighting_nothing_known")
        XCTAssertEqual(bench.world.writes, [])
    }

    func testAnotherKeyboardEndsIt() throws {
        for other in ["two", nil] {
            let bench = try ready()
            XCTAssertNil(bench.light(effect5))
            bench.world.keyboard = other
            XCTAssertEqual(bench.light(bright7), "bluetooth_lighting_other_keyboard")
            XCTAssertEqual(bench.world.writes.count, 10)
            XCTAssertNil(bench.known)
        }
        // One that the system does not name can be written to as long as it stays that way.
        let nameless = try ready { $0.keyboard = nil }
        XCTAssertNil(nameless.light(effect5))
        XCTAssertNil(nameless.light(bright7))
        XCTAssertEqual(nameless.world.writes.count, 20)
    }

    func testAFileThatIsNotSoundIsNoKnownBlock() throws {
        let bytes = overBluetooth(Fixture.real.bytes)
        func file(_ block: [UInt8], _ rest: String = #""source":"receiver","at":1000,"writes":0,"isStale":false"#) -> String {
            #"{"block":""# + ReceiverBlock.hex(block) + #"","# + rest + "}"
        }
        var noTrailer = bytes, wiredFlag = bytes
        noTrailer[127] = 0
        wiredFlag[14] = 0
        // Only the size is wrong: the flag and the trailer are where they belong.
        let short = Array(bytes[..<100] + bytes[101...]), long = Array(bytes[..<100] + [0] + bytes[100...])
        for (text, isKnown) in [
            (file(bytes), true), (file(noTrailer), false), (file(Array(bytes.dropFirst())), false), (file(bytes + [0]), false), (file([]), false),
            (file(short), false), (file(long), false), (file(wiredFlag), false), (file(bytes, #""source":"cable","at":1000,"writes":0,"isStale":false"#), false),
            (file(bytes, #""source":"receiver","at":1000,"writes":-1,"isStale":false"#), false),
            (file(bytes, #""source":"receiver","at":1000,"writes":0"#), false), (file(bytes, #""source":"receiver","at":1000,"isStale":false"#), false),
            (file(bytes, #""source":"receiver","writes":0,"isStale":false"#), false), ("", false), ("{}", false), ("[]", false),
        ] {
            let folder = try TemporaryFolder()
            try Data(text.utf8).write(to: folder.url.appendingPathComponent("bluetooth-known.json"))
            XCTAssertEqual(BluetoothKnownStore(directory: folder.url).load() != nil, isKnown, text)
        }
    }

    /// The app is killed in the middle: the mark is there from before the first packet, and the block is not.
    func testAnAppThatDiesInTheMiddleIsLockedAfterwards() throws {
        let bench = try ready()
        var isRight: [Bool] = []
        bench.world.onWrite = { _ in
            let data = try? Data(contentsOf: bench.folder.url.appendingPathComponent("bluetooth-write.json"))
            let memory = data.flatMap { try? JSONDecoder().decode(BluetoothMemory.self, from: $0) }
            isRight.append(memory?.running == "lighting" && bench.known == nil && BluetoothStore(directory: bench.folder.url).load().isLocked)
            isRight.append(bench.lighting.state == .ready) // the page goes on showing what it had
        }
        XCTAssertNil(bench.light(effect5))
        XCTAssertEqual(isRight, Array(repeating: true, count: 20))
    }

    func testWhatCannotBeSavedStopsIt() throws {
        // Before the first packet.
        for name in ["bluetooth-write.json", "bluetooth-known.json", "wireless-writes.jsonl"] {
            let bench = try ready()
            try bench.damageTheStore(name)
            XCTAssertEqual(bench.light(effect5), "bluetooth_no_journal", name)
            XCTAssertEqual(bench.world.writes, [], name)
        }
        // After it: what is known stays out of the file, and nothing more is written until it is in.
        let bench = try ready()
        bench.world.onWrite = { if $0 == 10 { try? bench.damageTheStore("bluetooth-known.json") } }
        XCTAssertNil(bench.light(effect5))
        XCTAssertEqual(bench.lighting.state, .unsaved)
        XCTAssertEqual(bench.light(bright7), "bluetooth_not_saved")
        try FileManager.default.removeItem(at: bench.folder.url.appendingPathComponent("bluetooth-known.json"))
        bench.pass(1)
        XCTAssertEqual(bench.lighting.state, .ready)
        XCTAssertEqual(bench.known?.bytes[10], 5)
        // The outcome itself: not in this run of the app.
        let other = try ready()
        other.world.onWrite = { if $0 == 10 { try? other.damageTheStore() } }
        XCTAssertNil(other.light(effect5))
        other.pass(2)
        XCTAssertEqual(other.light(bright7), "bluetooth_not_saved")
        XCTAssertTrue(BluetoothStore(directory: other.folder.url).load().isLocked)
    }

    // MARK: What it may change, and who may ask

    func testEffect18StaysOutAtBothEnds() throws {
        let bench = try ready()
        XCTAssertEqual(bench.light(.init(effectId: 18)), "bluetooth_lighting_game_mode")
        let playing = try ready { ($0.block[10], $0.block[9]) = (18, 1) }
        XCTAssertEqual(playing.lighting.state, .gameMode)
        XCTAssertEqual(playing.light(effect5), "bluetooth_lighting_game_mode")
        XCTAssertEqual(bench.world.writes + playing.world.writes, [])
    }

    /// Everything the controls can ask for, and nothing but effect, flag and slots changes.
    func testEachEditStaysInsideItsBounds() throws {
        let bench = try ready()
        let editing = ReceiverEditing(supportDirectory: bench.folder.url)
        let known = try XCTUnwrap(bench.known)
        var made = 0
        for effect in 0...19 {
            for change in [ReceiverEditing.Lighting(effectId: effect), .init(effectId: effect, brightness: 1), .init(effectId: effect, speed: 2), .init(effectId: effect, color: 3)] {
                guard let target = try? BluetoothTarget(known, lighting: { try editing.lighting(change, on: $0) }) else { continue }
                made += 1
                XCTAssertTrue(Set(target.intended.map(\.offset)).isSubset(of: Set([9, 10] + Array(58...93))))
                XCTAssertNotEqual(target.bytes[10], 18)
            }
        }
        XCTAssertGreaterThan(made, 40, "control")
        // Were the edit wrong, the type would not have it.
        for offset in 0..<128 {
            let isFree = offset == 9 || offset == 10 || (58...93).contains(offset)
            XCTAssertEqual((try? BluetoothTarget(known, lighting: { var other = $0; other[offset] ^= 1; return other })) != nil, isFree, "\(offset)")
        }
        XCTAssertNil(try? BluetoothTarget(known, lighting: { $0 + [0] }))
        XCTAssertNil(try? BluetoothTarget(known, lighting: { var other = $0; other[10] = 18; return other }))
        // Nor does one order take the block of another.
        let target = try BluetoothTarget(known) { var other = $0; other[10] = 5; return other }
        for order in [BluetoothOrder.b1, .b2] { XCTAssertNil(try? BluetoothReadyTarget(target, for: order, fresh: [])) }
        XCTAssertThrowsError(try BluetoothReadyTarget(target, for: .lighting, fresh: [])) { XCTAssertEqual($0 as? BluetoothRefusal, .notAnswering) }
    }

    func testNeitherSwitchOpensTheOther() throws {
        let bench = try BluetoothBench(isOn: true, isLightingOn: false)
        try bench.gather()
        XCTAssertEqual(bench.light(effect5), "bluetooth_lighting_off")
        XCTAssertFalse(bench.lighting.isWritable)
        try bench.monitor.setBluetoothWrites(false)
        try bench.monitor.setBluetoothLighting(true)
        XCTAssertEqual(bench.run(.b1, shown: "x"), "bluetooth_writes_off")
        XCTAssertNil(bench.light(effect5))
        // Allowed only on Bluetooth, and forbidden anywhere.
        try bench.monitor.setBluetoothLighting(false)
        bench.switchTo(.receiver)
        XCTAssertThrowsError(try bench.monitor.setBluetoothLighting(true)) { XCTAssertEqual($0 as? BluetoothRefusal, .notOnBluetooth) }
        XCTAssertNoThrow(try bench.monitor.setBluetoothLighting(false))
        XCTAssertEqual(bench.light(effect5), "not_on_bluetooth")
        for text in [#"{"experiments":{"bluetoothLighting":1}}"#, #"{"experiments":{"bluetoothLighting":"true"}}"#, #"{"experiments":{"bluetoothWrites":true}}"#] {
            let folder = try TemporaryFolder()
            try Data(text.utf8).write(to: folder.url.appendingPathComponent("preferences.json"))
            XCTAssertFalse(ExperimentsSetting(store: PreferencesStore(directory: folder.url)).allowsBluetoothLighting, text)
        }
    }

    func testItAsksForABackupThePermissionAndTheConnection() throws {
        let bench = try ready()
        bench.desk.bluetooth.hasWayBack = { false }
        XCTAssertEqual(bench.light(effect5), "bluetooth_no_backup")
        bench.desk.bluetooth.hasWayBack = { true }
        bench.world.openFailure = .noDevice
        XCTAssertEqual(bench.light(effect5), "bluetooth_not_opened")
        bench.world.openFailure = nil
        bench.world.permission = .denied
        XCTAssertEqual(bench.light(effect5), "bluetooth_no_access")
        XCTAssertEqual(bench.world.writes, [])
    }

    // MARK: Beside the two experiments

    /// B1 and B2 lock for the lighting, and the lighting for them.
    func testOneLockForAll() throws {
        let lab = try BluetoothBench(isOn: true, isLightingOn: true)
        lab.world.firmware = .spoils
        try lab.gather()
        XCTAssertNil(lab.run(.b1))
        lab.switchTo(.receiver)
        lab.switchTo(.bluetooth)
        XCTAssertEqual(lab.light(effect5), "bluetooth_locked")
        let bench = try BluetoothBench(isOn: true, isLightingOn: true)
        bench.world.deliversAll = true
        bench.world.spoiled = 100
        try bench.gather()
        XCTAssertNil(bench.light(effect5))
        XCTAssertEqual(bench.lighting.last?.outcome, .unexpected)
        try bench.gather()
        XCTAssertEqual(bench.run(.b1), "bluetooth_locked")
    }

    /// A run of an experiment waits for its whole read, and no lighting is written before that.
    func testAnExperimentEndsTheKnownBlock() throws {
        let bench = try BluetoothBench(isOn: true, isLightingOn: true)
        bench.world.block[10] = 1
        try bench.gather()
        XCTAssertNil(bench.run(.b1))
        XCTAssertNil(bench.known)
        XCTAssertEqual(bench.light(effect5), "bluetooth_lighting_nothing_known")
        bench.switchTo(.receiver)
        XCTAssertEqual(bench.last(.b1)?.check?.kind, .asIntended)
        bench.switchTo(.bluetooth)
        XCTAssertNil(bench.light(effect5))
        // And after a change of the lighting an experiment needs a whole read of its own.
        XCTAssertNotNil(bench.run(.b2))
        XCTAssertEqual(bench.world.writes.count, 20)
        // One that sends nothing leaves it.
        let other = try BluetoothBench(isOn: true, isLightingOn: true)
        try other.gather()
        let shown = other.state.steps[0].block
        other.world.arrives = { _ in [0] }
        XCTAssertEqual(other.run(.b1, shown: shown), "bluetooth_not_answering")
        XCTAssertNotNil(other.known)
    }

    /// The file of 0.13.0, with B2 not yet checked: the next whole read is held against it, strictly.
    func testAPendingCheckOfTheOldVersionIsStillMade() throws {
        for offset in [nil, 27] {
            let bench = try BluetoothBench(isOn: true, isLightingOn: true)
            try bench.gather()
            XCTAssertNil(bench.run(.b1))
            try bench.gather()
            XCTAssertNil(bench.run(.b2))
            let url = bench.folder.url.appendingPathComponent("bluetooth-write.json")
            var old = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            for key in ["lighting", "unclear", "review", "lockedFor"] { old[key] = nil }
            try JSONSerialization.data(withJSONObject: old).write(to: url)
            try FileManager.default.removeItem(at: bench.folder.url.appendingPathComponent("bluetooth-known.json"))
            let new = try BluetoothBench(reusing: bench.folder)
            new.world.block = bench.world.block
            if let offset { new.world.block[offset] ^= 1 }
            new.switchTo(.bluetooth)
            XCTAssertNil(new.last(.b2)?.check)
            XCTAssertEqual(new.light(effect5), "bluetooth_lighting_nothing_known")
            new.switchTo(.receiver)
            XCTAssertEqual(new.last(.b2)?.check?.kind, offset == nil ? .asIntended : .other)
            XCTAssertEqual(new.state.isLocked, offset != nil)
        }
    }

    func testAWriteOverTheReceiverEndsTheKnownBlockUntilItIsRead() throws {
        let bench = try ready()
        let read = try XCTUnwrap(bench.world.log.last { if case .block = $0 { true } else { false } })
        bench.desk.observe(.writeStarted(.fullWrite), at: Date())
        XCTAssertNil(bench.known)
        bench.desk.observe(read, at: Date())
        XCTAssertNotNil(bench.known)
        // A second attempt, or putting it back: what was read in between is no longer what is there.
        bench.switchTo(.receiver)
        let blocks = bench.world.log.compactMap { if case .block(let block) = $0 { block } else { nil } }
        let sent = ReceiverTarget(try XCTUnwrap(ReceiverBaseline(blocks[0], try XCTUnwrap(blocks.last))))
        for _ in 1...2 {
            for index in 0..<10 {
                bench.desk.observe(read, at: Date())
                XCTAssertNotNil(bench.known)
                bench.desk.observe(.packetSent(sent.packet(index), send: 1, status: 0), at: Date())
                XCTAssertNil(bench.known, "\(index)")
                XCTAssertEqual(bench.lighting.state, .none, "\(index)")
            }
            bench.desk.observe(read, at: Date())
            XCTAssertNotNil(bench.known)
        }
    }

    // MARK: Which keyboard it is

    func testAWholeReadSaysNothingAboutWhichKeyboardItIs() throws {
        let bench = try ready()
        XCTAssertNil(bench.known?.keyboard)
        XCTAssertNil(bench.light(effect5))
        XCTAssertEqual(bench.known?.keyboard, "one")
        bench.switchTo(.receiver)
        XCTAssertNotNil(bench.known)
        XCTAssertNil(bench.known?.keyboard, "no label before a write")
        bench.world.keyboard = "two"
        bench.switchTo(.bluetooth)
        XCTAssertNil(bench.known?.keyboard, "nor from being connected")
        XCTAssertNil(bench.light(bright7), "not refused for the label of the block before")
        XCTAssertEqual(bench.lighting.last?.outcome, .applied)
        XCTAssertEqual(bench.known?.keyboard, "two")
        // If it is another one, and that shows in packet 0 or 1, nothing goes out.
        let other = try ready()
        other.world.keyboard = "two"
        other.world.block[10] = 3
        XCTAssertEqual(other.light(effect5), "bluetooth_lighting_stale")
        XCTAssertEqual(other.world.writes, [])
    }

    // MARK: What cannot be saved allows nothing after the next start

    private func restarted(_ bench: BluetoothBench) throws -> BluetoothBench {
        try bench.allowNewFiles()
        let again = try BluetoothBench(reusing: bench.folder)
        again.world.block = bench.world.block
        again.switchTo(.bluetooth)
        return again
    }

    func testAStaleBlockThatCannotBeSavedIsGoneAfterARestart() throws {
        let bench = try ready()
        XCTAssertNotNil(bench.known, "control: a usable one is in the file")
        try bench.refuseNewFiles()
        bench.world.block[27] ^= 1
        bench.world.lastKeyAt = bench.world.time
        bench.pass(8)
        XCTAssertEqual(bench.lighting.state, .unsaved)
        XCTAssertEqual(bench.lighting.known?.config.isOld, true)
        XCTAssertNil(bench.known)
        bench.world.block[27] ^= 1
        let again = try restarted(bench)
        XCTAssertEqual(again.lighting.state, .none)
        XCTAssertEqual(again.light(effect5), "bluetooth_lighting_nothing_known")
    }

    func testTheSightOfTheCableThatCannotBeSavedHoldsAfterARestart() throws {
        let bench = try ready()
        XCTAssertNotNil(bench.known)
        try bench.refuseNewFiles()
        bench.switchTo(.wired)
        XCTAssertNil(bench.known)
        XCTAssertNil(bench.lighting.known)
        let again = try restarted(bench)
        XCTAssertEqual(again.lighting.state, .none)
        XCTAssertEqual(again.light(effect5), "bluetooth_lighting_nothing_known")
    }

    func testAReviewThatCannotBeSavedLeavesNothingToWriteFrom() throws {
        for isOnlyTheReview in [true, false] {
            let bench = try ready { $0.arrives = FakeBluetooth.common }
            bench.world.spoiled = 100
            XCTAssertNil(bench.light(effect5))
            XCTAssertNotNil(bench.known)
            if isOnlyTheReview { try bench.damageTheStore() } else { try bench.refuseNewFiles() }
            bench.switchTo(.receiver)
            XCTAssertEqual(bench.lighting.state, .unsaved)
            XCTAssertNil(bench.known)
            bench.switchTo(.bluetooth)
            bench.pass(3)
            XCTAssertNil(bench.known, "nor at a later look")
            XCTAssertEqual(bench.light(bright7), "bluetooth_not_saved")
            let again: BluetoothBench
            if isOnlyTheReview {
                try FileManager.default.removeItem(at: bench.folder.url.appendingPathComponent("bluetooth-write.json"))
                again = try BluetoothBench(reusing: bench.folder)
                again.switchTo(.bluetooth)
            } else { again = try restarted(bench) }
            XCTAssertEqual(again.light(bright7), "bluetooth_lighting_nothing_known")
        }
    }

    // MARK: Between the question and the write

    func testEverythingIsAskedAgainRightBeforeTheWrite() throws {
        typealias Change = (BluetoothBench, BluetoothKnown) throws -> Void
        func remember(_ change: (inout BluetoothMemory) -> Void) -> (BluetoothBench) throws -> Void {
            var memory = BluetoothMemory()
            change(&memory)
            return { [memory] in try BluetoothStore(directory: $0.folder.url).save(memory) }
        }
        let locked = remember { $0.isLocked = true }
        let held = remember { $0.unclear = .init(time: "", before: "", target: "") }
        let review = remember { $0.review = .init(readAt: "", changes: []) }
        let changes: [(String?, Change)] = [
            (nil, { _, _ in }),
            ("bluetooth_locked", { bench, _ in try locked(bench) }), ("bluetooth_lighting_held", { bench, _ in try held(bench) }),
            ("bluetooth_lighting_review", { bench, _ in try review(bench) }),
            ("bluetooth_lighting_stale", { bench, known in try BluetoothKnownStore(directory: bench.folder.url).save(known.outdated()) }),
            ("bluetooth_lighting_nothing_known", { bench, _ in try BluetoothKnownStore(directory: bench.folder.url).save(nil) }),
            ("bluetooth_lighting_off", { bench, _ in try bench.store.update { $0.experiments = Experiments() } }),
        ]
        for (code, change) in changes {
            let bench = try ready()
            let world = bench.world
            let situation = BluetoothSituation(
                presence: .bluetooth, access: .granted, now: Moment(date: Date(timeIntervalSince1970: world.time), uptime: world.time), lastKeyAt: 0)
            let target = try XCTUnwrap(bench.desk.bluetooth.target(for: effect5, situation))
            try change(bench, try XCTUnwrap(bench.known))
            // The files are what a desk starts from, so this one is in the state.
            let desk = ReceiverDesk(directory: bench.folder.url, setting: ExperimentsSetting(store: bench.store)).bluetooth
            let rest = WirelessRest(now: { world.time }, isQuiet: { true }, isAnyKeyDown: { false })
            let error = try world.withBluetoothWriter { channel in
                desk.change(
                    target, over: channel, rest: rest, lastKeyAt: { 0 }, notBefore: 0, date: { Date(timeIntervalSince1970: world.time) }, log: { _ in })
            }.get()
            XCTAssertEqual(error.map { BridgeFailure($0).code }, code)
            XCTAssertEqual(world.writes.count, code == nil ? 10 : 0, code ?? "control")
        }
    }

    /// The last read after a write stands in for the one before the next, but not over a sleep.
    func testAReadFromBeforeASleepDoesNotStandIn() throws {
        for slept in [0, 3600] as [TimeInterval] {
            let bench = try ready { $0.deliversAll = true }
            XCTAssertNil(bench.light(effect5))
            let reads = bench.world.bluetoothReads
            bench.world.slept += slept
            XCTAssertNil(bench.light(bright7))
            XCTAssertEqual(bench.world.bluetoothReads - reads, slept == 0 ? 1 : 2)
        }
    }

    // MARK: The outcome, by itself

    func testTheOutcomeByWhatWasRead() {
        let before = overBluetooth(Fixture.real.bytes)
        var after = before
        (after[10], after[66]) = (before[10] ^ 1, before[66] ^ 1)
        func read(_ block: [UInt8], _ indexes: [Int]) -> [BluetoothRun.Read.Packet] {
            indexes.map { .init(index: $0, payload: ReceiverBlock.hex(Array(block[$0 * 14..<min($0 * 14 + 14, 128)]))) }
        }
        var strange = after, odd = after
        strange[80] ^= 1 // in a slot
        odd[100] ^= 1
        let old = read(before, [0, 1]), new = read(after, [0, 1]), all = read(after, [0, 1, 4])
        var turned = after // with Fn, while it was read
        turned[10] = 12
        let fn = read(turned, [0, 1])
        for (sent, isEchoed, isUnanswered, reads, expected) in [
            (10, true, false, [all], .applied), (10, true, false, [old, all], .applied), (10, true, false, [new, read(after, [4])], .applied),
            (10, true, false, [new], .sent), (10, true, false, [old, new], .sent), (10, true, false, [old], .notApplied),
            (10, true, false, [], .sent), (10, true, false, [read(after, [0])], .sent), (10, true, false, [[], read(after, [1])], .sent),
            (10, true, false, [[]], .held), (10, true, false, [[], read(after, [4])], .held),
            (10, true, false, [new, old], .changed), (10, true, false, [new, read(before, [4])], .changed), (10, true, false, [fn], .changed),
            (10, true, false, [all, fn], .changed), (10, true, false, [all, read(strange, [5])], .changed),
            (10, true, false, [all, read(odd, [7])], .unexpected), (10, true, false, [fn, read(odd, [7])], .unexpected),
            (10, false, true, [all], .held), (10, false, false, [old], .held), (10, false, true, [], .held), (10, false, true, [fn], .held),
            (10, false, true, [read(odd, [7])], .unexpected),
            (4, false, true, [old], .notConfirmed), (4, true, false, [old], .notConfirmed), (4, true, false, [], .notConfirmed), (4, false, false, [], .notConfirmed),
            (4, false, true, [], .held), (4, false, false, [[]], .held), (4, false, false, [fn], .changed),
            (4, false, false, [new], .unexpected), (0 + 9, false, true, [old, new], .unexpected),
        ] as [(Int, Bool, Bool, [[BluetoothRun.Read.Packet]], BluetoothLightingOutcome)] {
            XCTAssertEqual(
                BluetoothLightingOutcome.of(
                    before: before, intended: after, sent: Array(0..<sent), isEchoed: isEchoed, isUnanswered: isUnanswered, reads: reads),
                expected, "\(sent) \(isEchoed) \(isUnanswered) \(reads)")
        }
        // The byte that tells the link does not count.
        var flagged = after
        flagged[14] = 1
        XCTAssertEqual(BluetoothLightingOutcome.of(before: before, intended: after, sent: Array(0..<10), isEchoed: true, isUnanswered: false, reads: [read(flagged, [0, 1, 4])]), .applied)
    }

    func testThePageChangesItThroughTheBridge() throws {
        let bench = try ready()
        final class Box: @unchecked Sendable { var replies: [Result<String, BridgeFailure>] = [] }
        let box = Box()
        let service = BridgeService(
            controller: Controller(
                openTransport: { XCTFail("not the cable's business"); throw Hi75Error.deviceNotFound }, listDevices: { [] }, supportDirectory: bench.folder.url),
            access: .full, wireless: bench.monitor, language: LanguageSetting(.vi, store: nil) { _ in },
            setup: SetupSetting(SetupProgress(), store: nil), openSettings: {}, reopen: {})
        func call(_ method: String, _ params: [String: Any]) -> Result<String, BridgeFailure>? {
            let answered = expectation(description: method)
            service.submit(["method": method, "params": params], from: BridgeSender(isMainFrame: true, scheme: "hi75", host: "app", port: 0)) {
                box.replies.append($0)
                answered.fulfill()
            }
            wait(for: [answered], timeout: 10)
            return box.replies.last
        }
        guard case .success(let json) = call("bluetoothLighting", ["effectId": 7, "brightness": 2]) else { return XCTFail("refused") }
        let reply = try JSONDecoder().decode(BluetoothLightingAnswer.self, from: Data(json.utf8)).wireless.bluetoothLighting
        XCTAssertEqual(reply.last?.outcome, .applied)
        XCTAssertEqual(reply.known?.config.effectId, 7)
        XCTAssertEqual(bench.world.writes.count, 10)
        // The same once more: an answer of its own, though the last change is still told.
        guard case .success(let again) = call("bluetoothLighting", ["effectId": 7, "brightness": 2]) else { return XCTFail("refused") }
        let answer = try JSONDecoder().decode(BluetoothLightingAnswer.self, from: Data(again.utf8))
        XCTAssertTrue(answer.isUnchanged)
        XCTAssertEqual(answer.wireless.bluetoothLighting.last, reply.last)
        XCTAssertFalse(try JSONDecoder().decode(BluetoothLightingAnswer.self, from: Data(json.utf8)).isUnchanged)
        guard case .failure(let nothing) = call("bluetoothLightingReview", [:]) else { return XCTFail("taken") }
        XCTAssertEqual(nothing.code, "bluetooth_lighting_nothing_to_review")
        guard case .success = call("labSetBluetoothLighting", ["isOn": false]) else { return XCTFail("refused") }
        guard case .failure(let off) = call("bluetoothLighting", ["effectId": 5]) else { return XCTFail("taken") }
        XCTAssertEqual(off.code, "bluetooth_lighting_off")
        XCTAssertEqual(bench.world.writes.count, 10)
    }

    func testRefusalsHaveCodesOfTheirOwn() {
        let failures = BluetoothLightingRefusal.allCases.map(\.failure) + BluetoothRefusal.allCases.map(\.failure)
        XCTAssertEqual(Set(failures.map(\.code)).count, failures.count)
        for refusal in BluetoothLightingRefusal.allCases { XCTAssertEqual(BridgeFailure(refusal), refusal.failure) }
    }
}
