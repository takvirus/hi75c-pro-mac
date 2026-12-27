import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// The experiments of the lab against `FakeReceiver`. Round 2 is closed in the app; here it is opened to
/// show what it would do on every keyboard that could be thought of.
final class LabTests: XCTestCase {
    private typealias Firmware = FakeReceiver.Firmware
    private let list = [0, 1, 2, 3, 4, 4, 6, 7, 8, 9]
    private let real = Fixture.real.bytes
    private let otherEffect = Fixture.real([10: 1]).bytes
    private let all = Array(0..<10)

    private func run(_ experiment: LabExperiment, on bench: ReceiverBench) -> String? {
        bench.perform(.experiment(experiment, isRestarted: experiment.plan.needsRestart))
    }

    private func last(_ experiment: LabExperiment, _ bench: ReceiverBench) throws -> LabRun {
        try XCTUnwrap(bench.monitor.labState().steps.first { $0.id == experiment }?.last, experiment.rawValue)
    }

    /// A bench on which `experiment` may run: the ones before it went well on the measured keyboard, and
    /// everything is as at the start again.
    private func bench(for experiment: LabExperiment) throws -> ReceiverBench {
        let bench = try ReceiverBench(isRound2Open: true)
        for earlier in LabExperiment.allCases.prefix(while: { $0 != experiment }) {
            XCTAssertNil(run(earlier, on: bench))
            bench.world.block = real
            bench.world.powerCycle()
        }
        return bench
    }

    // MARK: How each one goes

    func testTheThreeExperimentsOnTheMeasuredKeyboard() throws {
        let bench = try ReceiverBench(isRound2Open: true)
        let world = bench.world
        bench.tick()
        for (n, experiment) in LabExperiment.allCases.enumerated() {
            XCTAssertEqual(bench.monitor.labState().steps.map(\.isEnabled), (0..<3).map { $0 <= n })
            let before = world.block, sent = world.writes.count
            if experiment == .y3 { world.powerCycle() }
            XCTAssertNil(run(experiment, on: bench))
            let result = try last(experiment, bench)
            XCTAssertEqual(result.verdict, experiment == .y2 ? .fromStored : .kept)
            XCTAssertEqual(world.indexes.dropFirst(sent).map { $0 }, (experiment == .y2 ? [5] : []) + list)
            XCTAssertEqual(result.packets.map(\.index), (experiment == .y2 ? [5] : []) + list)
            XCTAssertEqual(result.packets.map(\.isLone), result.packets.indices.map { experiment == .y2 && $0 == 0 })
            XCTAssertEqual(result.packets.map(\.echoMs), result.packets.map { $0.index == 9 ? 27 : 8 })
            XCTAssertTrue(result.packets.allSatisfy { $0.isEchoed && !$0.isRefused })
            XCTAssertEqual(result.events, [.init(text: "07 00 00 00", afterMs: 600)])
            XCTAssertEqual(result.intended, [.init(offset: 10, before: before[10], after: before[10] == 1 ? 2 : 1)])
            XCTAssertEqual(result.reads.map(\.name), experiment == .y2 ? ["R1", "R2", "R3"] : ["R1", "R2"])
            XCTAssertEqual(result.reads.map(\.afterMs), experiment == .y2 ? [600, 600, 2500] : [600, 2500])
            XCTAssertEqual(result.reads.map(\.changes), (experiment == .y2 ? [[]] : []) + [result.intended, result.intended])
            XCTAssertNil(result.undo)
            XCTAssertEqual(result.lone, experiment == .y2 ? [.init(offset: 70, before: 4, after: 3)] : nil)
            XCTAssertEqual(result.restart, experiment == .y3 ? .init(isAttested: true, seen: []) : nil)
        }
        XCTAssertEqual(try bench.story(), ["Y1", "Y2", "Y3"].flatMap { ["\($0) started", "\($0) ended \($0 == "Y2" ? "fromStored" : "kept")"] })
        XCTAssertFalse(bench.monitor.labState().isLocked)
        let lines = world.log.map(\.text)
        for line in ["Y2: read R1", "Y2: read R2", "Y2: read R3", "Y3: read R2", "packet 9: echo after 27 ms", "write Y1: kept"] {
            XCTAssertTrue(lines.contains(line), line)
        }
        let journal = try XCTUnwrap(try bench.journal().first { $0["kind"] as? String == "Y2" && $0["phase"] as? String == "ended" })
        let attempts = try XCTUnwrap(journal["attempts"] as? [[String: Any]])
        XCTAssertEqual(attempts.flatMap { ($0["readBacks"] as? [[String: String]] ?? []).map { $0["name"] } }, ["R1", "R2", "R3"])
        XCTAssertEqual((attempts[0]["packets"] as? [[String: Any]])?.map { $0["echoMs"] as? Int }, [8])
        XCTAssertNotNil(journal["lone"])

        // After a new start all of it is still there.
        let later = try ReceiverBench(isRound2Open: true, reusing: bench.folder)
        later.tick()
        XCTAssertEqual(later.monitor.labState().steps, bench.monitor.labState().steps)
        XCTAssertEqual(later.monitor.labState().intended?.with, "Y3")
    }

    /// Every outcome, and the keyboard that brings it about: what is sent, what is left standing.
    func testEveryOutcome() throws {
        struct Case {
            let name: String
            let experiment: LabExperiment
            let set: (FakeReceiver) -> Void
            let verdict: ReceiverVerdict
            /// After the experiment's own packets.
            var sent: [Int] = []
            var own: [Int]?
            var undo: ReceiverVerdict?
            var isLocked = false
        }
        func on(_ firmware: Firmware) -> (FakeReceiver) -> Void { { $0.firmware = firmware } }
        let lost: (Int) -> (FakeReceiver) -> Void = { index in { $0.echo = { i, _ in i == index ? .none : .same } } }
        let cases = [
            Case(name: "wants all ten", experiment: .y1, set: on(.needsAllTen), verdict: .notApplied),
            Case(name: "ignores", experiment: .y1, set: on(.ignores), verdict: .notApplied),
            Case(name: "counts to ten", experiment: .y1, set: on(.countsToTen), verdict: .kept),
            Case(name: "holds what was sent long ago", experiment: .y1, set: { $0.firmware = .keepsLastSent; $0.buffer[72] = 1 }, verdict: .unexpected, sent: all, undo: .undone, isLocked: true),
            Case(name: "holds what was sent just before", experiment: .y1, set: on(.keepsLastSent), verdict: .kept),
            Case(name: "emptied by a read", experiment: .y1, set: on(.zeroedByRead), verdict: .unexpected, sent: all, undo: .undone, isLocked: true),
            Case(name: "emptied after a write", experiment: .y1, set: on(.zeroedAfterApply), verdict: .unexpected, sent: all, undo: .undone, isLocked: true),
            Case(name: "one behind the other", experiment: .y1, set: on(.arrivalOrder), verdict: .unexpected, sent: all, undo: .undone, isLocked: true),
            Case(name: "emptied by a gap", experiment: .y1, set: on(.clearedByAGap), verdict: .unexpected, sent: all, undo: .undone, isLocked: true),
            Case(name: "filled with the lone packet", experiment: .y2, set: on(.keepsLastSent), verdict: .fromLastSent, sent: all, undo: .undone),
            Case(name: "a lone packet is applied", experiment: .y2, set: on(.storesByIndex), verdict: .unexpected, sent: all, own: [5], undo: .undone, isLocked: true),
            Case(name: "wants all ten after all", experiment: .y2, set: { $0.firmware = .ignores }, verdict: .notApplied),
            Case(name: "empty after power-on", experiment: .y3, set: { $0.firmware = .zeroedAtPowerOn; $0.powerCycle() }, verdict: .unexpected, sent: all, undo: .undone, isLocked: true),
            Case(name: "an echo is lost", experiment: .y1, set: lost(3), verdict: .unconfirmed, own: [0, 1, 2, 3]),
            Case(name: "the echo of the lone packet is lost", experiment: .y2, set: lost(5), verdict: .unconfirmed, own: [5]),
            Case(name: "applied, and the last echo is lost", experiment: .y1, set: { $0.echo = { i, n in i == 9 && n == 1 ? .none : .same } }, verdict: .unexpected, sent: all, undo: .undone, isLocked: true),
            Case(name: "refused", experiment: .y1, set: { $0.echo = { _, _ in .refusal } }, verdict: .unconfirmed, own: [0]),
            Case(name: "another echo", experiment: .y1, set: { $0.echo = { _, n in n == 1 ? .different : .same } }, verdict: .unconfirmed, own: [0]),
            Case(name: "never read whole again", experiment: .y1, set: { $0.isLost = { $0 > 2 && $1 == 6 } }, verdict: .unexpected, sent: all + all, undo: .unknown, isLocked: true),
            Case(name: "lone, and never read whole again", experiment: .y2, set: { world in let from = world.configReads + 2; world.isLost = { $0 > from && $1 == 6 } },
                 verdict: .unexpected, sent: all + all, own: [5], undo: .unknown, isLocked: true),
            Case(name: "the lone packet, put back to no avail", experiment: .y2, set: { world in
                world.firmware = .keepsLastSent
                let before = world.writes.count
                world.onWrite = { if $0 == before + 12 { world.isAsleep = true } }
            }, verdict: .fromLastSent, sent: [0, 0, 0] + [0, 0, 0], undo: .unknown, isLocked: true),
        ]
        XCTAssertEqual(Set(cases.map(\.verdict)).union([.fromStored]), [.kept, .fromStored, .fromLastSent, .notApplied, .unconfirmed, .unexpected], "each at least once")
        for item in cases {
            let bench = try bench(for: item.experiment)
            item.set(bench.world)
            let sent = bench.world.writes.count
            XCTAssertNil(run(item.experiment, on: bench), item.name)
            let result = try last(item.experiment, bench)
            XCTAssertEqual(result.verdict, item.verdict, item.name)
            XCTAssertEqual(result.undo, item.undo, item.name)
            let own = item.own ?? (item.experiment == .y2 ? [5] : []) + list
            XCTAssertEqual(result.packets.map(\.index), own, item.name)
            XCTAssertEqual(Array(bench.world.indexes.dropFirst(sent)), own + item.sent, item.name)
            XCTAssertEqual(bench.monitor.labState().isLocked, item.isLocked, item.name)
            let isStanding = item.verdict == .kept || item.verdict == .fromStored
            if item.undo != .unknown { XCTAssertEqual(bench.world.block, isStanding ? otherEffect : real, item.name) }
            // The gates, now and after a new start.
            for bench in [bench, try ReceiverBench(isRound2Open: true, reusing: bench.folder)] {
                bench.world.block = real
                bench.world.isAsleep = true
                let next = LabExperiment.allCases.firstIndex(of: item.experiment)! + 1
                if next < LabExperiment.allCases.count {
                    let isOpen = item.verdict == LabExperiment.allCases[next].plan.opensAfter?.verdict
                    XCTAssertEqual(run(LabExperiment.allCases[next], on: bench), item.isLocked ? "lab_locked" : isOpen ? "receiver_not_answering" : "lab_not_yet", item.name)
                }
                XCTAssertEqual(run(item.experiment, on: bench), item.isLocked ? "lab_locked" : "receiver_not_answering", "\(item.name): once more")
            }
        }
    }

    /// The rule of the round, over every experiment, every keyboard, and an echo lost at any place: it
    /// ends as before, as intended or put back, and no setting but the effect and the slots of effects 7
    /// to 13 is ever another one. Of the keyboards that fit what was measured in round 1, one breaks the
    /// second half, and it is the reason the round is closed.
    func testWhatAnExperimentCanTouch() throws {
        let allowed = Set([10] + Array(70...83))
        var touched: [String: Set<Int>] = [:]
        var population = 0
        for experiment in LabExperiment.allCases {
            for firmware in Firmware.allCases where firmware != .corrupts {
                for lostAt in [nil] + (0..<11).map(Optional.init) {
                    let bench = try bench(for: experiment)
                    let world = bench.world
                    world.firmware = firmware
                    if experiment == .y3 { world.powerCycle() }
                    let first = world.writes.count
                    world.echo = { [unowned world] _, _ in lostAt.map { world.writes.count == first + $0 + 1 } == true ? .none : .same }
                    world.onConfigRead = { [unowned world, real] _ in
                        touched["\(firmware)", default: []].formUnion((0..<128).filter { world.block[$0] != real[$0] })
                    }
                    XCTAssertNil(run(experiment, on: bench))
                    let name = "\(experiment) on \(firmware), echo \(lostAt.map(String.init) ?? "-")"
                    let result = try last(experiment, bench)
                    switch result.verdict {
                    case .kept, .fromStored: XCTAssertEqual(world.block, otherEffect, name)
                    case .notApplied, .unconfirmed: XCTAssertEqual(world.block, real, name)
                    case .fromLastSent, .unexpected:
                        XCTAssertEqual(world.block, real, name)
                        XCTAssertEqual(result.undo, .undone, name)
                    default: XCTFail("\(name): \(result.verdict)")
                    }
                    XCTAssertEqual(bench.monitor.labState().isLocked, result.verdict == .unexpected, name)
                    population += 1
                }
            }
        }
        XCTAssertEqual(population, 3 * 12 * 12)
        let breaking = touched.filter { !$0.value.isSubset(of: allowed) }
        XCTAssertEqual(
            breaking.keys.filter { name in Firmware.gathering.contains { "\($0)" == name } }, ["clearedByAGap"],
            "the one known keyboard that breaks the rule; `LabRound2` is closed because of it")
        // This one stores a lone packet at once, which the real one was seen not to do.
        XCTAssertEqual(breaking.keys.sorted(), ["clearedByAGap", "storesInOrder"])
        XCTAssertTrue(try XCTUnwrap(breaking["clearedByAGap"]).isSuperset(of: [1, 2, 3, 24, 57]), "it loses the first settings, too")
        XCTAssertTrue(touched.values.contains { $0.contains(70) }, "control: the slots are looked at")
    }

    /// A round that ended without effect may leave packets in the keyboard's buffer. The lighting is
    /// written right all the same.
    func testTheLightingAfterAnExperiment() throws {
        for firmware in Firmware.gathering {
            for lostAt in [nil, 4, 9] {
                let bench = try bench(for: .y1)
                bench.world.firmware = firmware
                bench.world.echo = { i, n in i == lostAt && n == 1 ? .none : .same }
                XCTAssertNil(run(.y1, on: bench))
                bench.world.echo = { _, _ in .same }
                for (effect, brightness) in [(10, 3), (15, 2), (8, 1)] {
                    XCTAssertNil(bench.perform(.lighting(.init(effectId: effect, brightness: brightness))), "\(firmware)")
                    XCTAssertEqual(bench.world.block[10], UInt8(effect), "\(firmware)")
                    XCTAssertEqual(bench.world.block[58 + 2 * (effect - 1)], UInt8(brightness), "\(firmware)")
                }
                let expected = Fixture.real([10: 8, 72: 1, 76: 3, 86: 2]).bytes
                XCTAssertEqual(bench.world.block, expected, "\(firmware)")
            }
        }
    }

    /// The keyboard applies its buffer when packet 9 comes. On one that empties the buffer afterwards, a
    /// second packet 9 alone would apply nothing but zeros, so it never gets one: without its echo the
    /// block is read back, and found right.
    func testAResentLastPacketOnAKeyboardThatEmptiesItsBuffer() throws {
        let bench = try ReceiverBench()
        let world = bench.world
        world.firmware = .zeroedAfterApply
        world.echo = { i, n in i == 9 && n == 1 ? .none : .same }
        var seen: [[UInt8]] = []
        world.onConfigRead = { [unowned world] _ in seen.append(world.block) }
        XCTAssertNil(bench.perform(.lighting(.init(effectId: 1))))
        XCTAssertEqual(seen, [real, real, otherEffect], "two before, one after")
        XCTAssertEqual(world.indexes, all)
        XCTAssertEqual(world.block, otherEffect)
        XCTAssertEqual(try bench.story(), ["fullWrite started", "fullWrite ended written"])
        // All that fit round 1, and whatever comes instead of the echo: as before or as wished, at every read.
        for firmware in Firmware.gathering {
            for answer in [FakeReceiver.Echo.same, .none, .refusal, .commandRefusal, .different] {
                let bench = try ReceiverBench()
                let world = bench.world, name = "\(firmware), \(answer)"
                world.firmware = firmware
                world.echo = { i, n in i == 9 && n == 1 ? answer : .same }
                world.onConfigRead = { [unowned world, real, otherEffect] _ in XCTAssertTrue([real, otherEffect].contains(world.block), name) }
                XCTAssertNil(bench.perform(.lighting(.init(effectId: 1))), name)
                XCTAssertEqual(world.block, otherEffect, name)
                let isRefused = answer == .refusal || answer == .commandRefusal
                XCTAssertEqual(world.indexes, isRefused ? all + all : all, name)
            }
        }
    }

    /// In every write there is: one packet 9 for each time packet 8 went before it, and none alone.
    func testTheLastPacketIsNeverSentAgainAlone() throws {
        func check(_ indexes: [Int], count: Int, _ name: String) {
            XCTAssertEqual(indexes.filter { $0 == 9 }.count, count, name)
            for (n, index) in indexes.enumerated() where index == 9 { XCTAssertEqual(n > 0 ? indexes[n - 1] : -1, 8, name) }
        }
        for answer in [FakeReceiver.Echo.none, .refusal, .commandRefusal, .different] {
            // The lighting, and with it the block put back: two attempts each.
            let bench = try ReceiverBench()
            bench.world.firmware = .ignores
            bench.world.echo = { i, _ in i == 9 ? answer : .same }
            XCTAssertEqual(bench.perform(.lighting(.init(effectId: 1))), "receiver_write_unchanged")
            XCTAssertEqual(try bench.story().filter { $0.hasSuffix("started") }, ["fullWrite started", "undo started"])
            check(bench.world.indexes, count: 3, "lighting, \(answer)")
            // The experiments, which send every packet once.
            for experiment in LabExperiment.allCases {
                let bench = try self.bench(for: experiment)
                let before = bench.world.writes.count
                bench.world.echo = { i, _ in i == 9 ? answer : .same }
                XCTAssertNil(run(experiment, on: bench))
                let sent = Array(bench.world.indexes.dropFirst(before))
                check(sent, count: sent.filter { $0 == 8 }.count, "\(experiment), \(answer)")
                XCTAssertTrue(sent.contains(9), "control: it came that far")
            }
        }
        // Control: any other packet does get its three.
        let bench = try ReceiverBench()
        bench.world.echo = { i, n in i == 8 && n < 3 ? .none : .same }
        XCTAssertNil(bench.perform(.lighting(.init(effectId: 1))))
        XCTAssertEqual(bench.world.indexes, Array(0..<8) + [8, 8, 8, 9])
    }

    // MARK: What it changes

    func testWhatTheExperimentsChange() throws {
        for effect in FirmwareEffects.fnCycle {
            for (brightness, most) in [(4, 4), (3, 4), (0, 4), (2, 2), (1, 2)] {
                let slot = (7...13).contains(effect) ? 58 + 2 * (effect - 1) : 70
                let bench = try bench(for: .y2)
                bench.world.block = Fixture.real([10: UInt8(effect), 9: effect == 18 ? 1 : 0, slot: UInt8(brightness)]).bytes
                try CalibrationStore(url: bench.folder.url.appendingPathComponent("calibration.json")).save(Fixture.calibration(max: most))
                XCTAssertNil(run(.y2, on: bench))
                let result = try last(.y2, bench)
                XCTAssertEqual(result.lone, [.init(offset: slot, before: UInt8(brightness), after: UInt8(brightness == most ? most - 1 : most))], "\(effect)")
                // The keyboard keeps byte 9 with effect 18, and no other effect may have it.
                let flag = effect == 18 ? [ByteChange(offset: 9, before: 1, after: 0)] : []
                XCTAssertEqual(result.intended, flag + [.init(offset: 10, before: UInt8(effect), after: effect == 1 ? 2 : 1)])
                XCTAssertEqual(result.verdict, .fromStored)
            }
        }
    }

    /// An edit that strays out of its packet is refused before anything is sent.
    func testAnExperimentStaysInsideItsPacket() throws {
        for experiment in [LabExperiment.y1, .y2] {
            let bench = try bench(for: experiment)
            let before = bench.world.writes.count
            for offset in 14..<126 {
                bench.desk.editing.compute = { edit, current, calibration in
                    var bytes = try edit.result(from: current, calibration: calibration).bytes
                    bytes[offset] ^= 1
                    return ValidatedConfig(bytes)!
                }
                XCTAssertEqual(run(experiment, on: bench), "edit_out_of_bounds", "\(experiment) \(offset)")
                XCTAssertEqual(bench.world.writes.count, before)
            }
        }
    }

    /// Every combination of reads and echoes, by itself.
    func testTheVerdict() throws {
        let bench = try ReceiverBench()
        let world = bench.world
        let rest = WirelessRest(now: { world.time }, isQuiet: { true }, isAnyKeyDown: { false })
        let baseline = try XCTUnwrap(try world.withReceiver { channel -> ReceiverBaseline? in
            let blocks = (0..<2).compactMap { _ in
                while channel.nextReport(within: 0.5) != nil {}
                return ReceiverRead.take(from: channel, over: ReceiverConnection(id: nil), rest: rest, next: channel.nextReport, log: { _ in }).block
            }
            return ReceiverBaseline(blocks[0], blocks[1])
        }.get())
        let a = real, b = otherEffect, c = Fixture.real([10: 1, 72: 4]).bytes, lone = Fixture.real([72: 4]).bytes, x = Fixture.real([90: 0]).bytes
        let rows: [(LabExperiment, [[UInt8]?], Bool, ReceiverVerdict)] = [
            (.y1, [b, b], true, .kept), (.y1, [a, b], true, .kept), (.y1, [nil, b], true, .kept), (.y1, [a, a], true, .notApplied), (.y1, [b, a], true, .notApplied),
            (.y1, [b, nil], true, .unexpected), (.y1, [x, b], true, .unexpected), (.y1, [b, x], true, .unexpected), (.y1, [c, c], true, .unexpected),
            (.y1, [a, a], false, .unconfirmed), (.y1, [nil, a], false, .unconfirmed), (.y1, [b, b], false, .unexpected), (.y1, [b, a], false, .unexpected),
            (.y1, [a, nil], false, .unexpected), (.y1, [], true, .unexpected), (.y3, [b, b], true, .kept), (.y3, [a, a], true, .notApplied),
            (.y2, [a, b, b], true, .fromStored), (.y2, [a, c, c], true, .fromLastSent), (.y2, [a, a, a], true, .notApplied), (.y2, [a, lone, lone], true, .unexpected),
            (.y2, [lone], true, .unexpected), (.y2, [b, b, b], true, .unexpected), (.y2, [nil, b, b], true, .unexpected), (.y2, [a], false, .unconfirmed),
            (.y2, [a, c, c], false, .unexpected), (.y2, [a, x, b], true, .unexpected),
        ]
        for (n, (experiment, reads, isEchoed, verdict)) in rows.enumerated() {
            let targets = try experiment.targets(from: baseline, bench.desk.editing)
            XCTAssertEqual(targets.writeWithLone, experiment == .y2 ? c : nil, "control")
            XCTAssertEqual(experiment.verdict(before: a, targets: targets, reads: reads, isEchoed: isEchoed), verdict, "row \(n)")
        }
    }

    // MARK: What has to be so before one runs

    func testRoundTwoIsClosedInThisBuild() throws {
        let bench = try ReceiverBench()
        bench.tick()
        for experiment in LabExperiment.allCases {
            for isRestarted in [true, false] {
                XCTAssertEqual(bench.perform(.experiment(experiment, isRestarted: isRestarted)), "lab_closed")
            }
        }
        // Not even with the switch off, on another link or in a locked lab is there another answer.
        XCTAssertEqual(try ReceiverBench(isOn: false).perform(.experiment(.y1)), "lab_closed")
        XCTAssertEqual(bench.monitor.labState().steps.map(\.isEnabled), [false, false, false])
        XCTAssertEqual(bench.world.writes, [])
        XCTAssertEqual(try bench.story(), [])
        XCTAssertEqual(bench.world.configReads, 1, "not even a read")
        XCTAssertNil(bench.perform(.lighting(.init(effectId: 1))), "control: the lighting is not the lab's")
    }

    func testY3WantsTheWordOfTheOwnerAndSaysWhatTheAppSaw() throws {
        let bench = try bench(for: .y3)
        let sent = bench.world.writes.count
        XCTAssertEqual(bench.perform(.experiment(.y3)), "lab_needs_restart")
        XCTAssertEqual(bench.world.writes.count, sent)
        XCTAssertEqual(bench.monitor.labState().steps.map(\.needsRestart), [false, false, true])
        bench.world.isAsleep = true
        bench.world.lastKeyAt = bench.world.time
        bench.pass(12)
        bench.world.isAsleep = false
        let linkUp = try XCTUnwrap(WirelessEvent(WirelessFixture.packet(0x0A, count: 1, index: 0, [2, 1, 0, 0])))
        bench.desk.observe(.event(linkUp), at: Date(timeIntervalSince1970: bench.world.time))
        bench.desk.observe(.event(try XCTUnwrap(WirelessEvent(WirelessFixture.push))), at: Date()) // the battery
        XCTAssertNil(bench.perform(.lighting(.init(effectId: 10))))
        let again = try ReceiverBench(isRound2Open: true, reusing: bench.folder) // also after a new start
        XCTAssertNil(again.perform(.experiment(.y3, isRestarted: true)))
        let restart = try XCTUnwrap(try last(.y3, again).restart)
        XCTAssertTrue(restart.isAttested)
        XCTAssertEqual(restart.seen.map(\.kind), [.silence, .linkEvent, .write])
        // Y2 anew begins a new count.
        XCTAssertNil(run(.y2, on: again))
        XCTAssertNil(run(.y3, on: again))
        XCTAssertEqual(try last(.y3, again).restart?.seen, [])
        for _ in 0..<30 { again.desk.observe(.asleep, at: Date()) }
        XCTAssertNil(run(.y3, on: again))
        XCTAssertEqual(try last(.y3, again).restart?.seen.count, 20)
    }

    /// A key held down keeps a packet from going out, and what has begun is not finished later.
    func testNoPacketOfAnExperimentGoesOutWhileAKeyIsHeld() throws {
        let bench = try bench(for: .y1)
        let world = bench.world
        world.onConfigRead = { n in if n == 2 { world.lastKeyAt = world.time; world.isKeyHeld = true } }
        XCTAssertEqual(run(.y1, on: bench), "keys_in_use")
        XCTAssertEqual(world.writes, [])
        XCTAssertEqual(try bench.story(), ["Y1 started", "Y1 ended unchanged"])
        XCTAssertFalse(bench.monitor.labState().isLocked)
        XCTAssertFalse(try ReceiverBench(reusing: bench.folder).monitor.labState().isLocked, "nor after a new start")
        world.isKeyHeld = false
        world.onConfigRead = { _ in }
        // Held for a while after the fourth packet: nothing more is sent, and the reads say as before.
        var releaseAt = TimeInterval.infinity
        world.onWrite = { n in if n == 4 { world.isKeyHeld = true; releaseAt = world.time + 6 } }
        world.onLook = { if world.time >= releaseAt { world.isKeyHeld = false } }
        XCTAssertNil(run(.y1, on: bench))
        XCTAssertEqual(world.indexes, [0, 1, 2, 3])
        XCTAssertEqual(try last(.y1, bench).verdict, .unconfirmed)
    }

    // MARK: What is remembered

    /// As 0.11.0 left it on the owner's Mac: X1 as expected, X2 ignored, not locked.
    private static func fileOf0110(running: String = "") -> String {
        let look = #"{"changes":[],"gap":null}"#
        func result(_ name: String, _ intended: String, _ verdict: String) -> String {
            #"{"early":\#(look),"events":[],"experiment":"\#(name)","intended":\#(intended),"isEchoed":true,"isRefused":false,"late":\#(look),"sends":1,"time":"2026-12-27T02:00:00Z","undo":null,"verdict":"\#(verdict)"}"#
        }
        let block = Hex.compact(Fixture.real([10: 1]).bytes).uppercased()
        return #"{"isLocked":false,\#(running)"lastIntended":{"block":"\#(block)","experiment":"X2"},"results":[\#(result("X1", "[]", "asExpected")),"#
            + result("X2", #"[{"after":1,"before":8,"offset":10}]"#, "ignored") + "]}"
    }

    func testTheFileOf0110IsReadAndDoesNotLock() throws {
        let name = "wireless-lab.json"
        let bench = try ReceiverBench(isRound2Open: true, change: { try Data(Self.fileOf0110().utf8).write(to: $0.appendingPathComponent(name)) })
        bench.tick()
        let state = bench.monitor.labState()
        XCTAssertFalse(state.isLocked)
        XCTAssertEqual(state.concluded.map(\.experiment), [.x1, .x2])
        XCTAssertEqual(state.concluded.map(\.verdict), [.asExpected, .ignored])
        XCTAssertEqual(state.concluded[1].intended, [.init(offset: 10, before: 8, after: 1)])
        XCTAssertEqual(state.intended, .init(with: "X2", changes: [.init(offset: 10, before: 1, after: 8)]))
        XCTAssertEqual(state.steps.map(\.isEnabled), [true, false, false])
        // What is added leaves round 1 as it was.
        XCTAssertNil(run(.y1, on: bench))
        let later = try ReceiverBench(reusing: bench.folder).monitor.labState()
        XCTAssertEqual(later.concluded, state.concluded)
        XCTAssertEqual(later.steps[0].last?.verdict, .kept)
        // One that never came to its end does lock, whatever its round.
        for name in ["X2", "Y1"] {
            let text = Self.fileOf0110(running: #""running":"\#(name)","#)
            let cut = try ReceiverBench(isRound2Open: true, change: { try Data(text.utf8).write(to: $0.appendingPathComponent("wireless-lab.json")) })
            XCTAssertTrue(cut.monitor.labState().isLocked, name)
            XCTAssertEqual(cut.monitor.labState().concluded.count, 2, "and is still shown")
        }
    }

    /// `wireless-lab.json` as 0.11.0 left it after round 1 on the real keyboard, to the letter.
    private static let realFileOf0110 = """
        {
          "isLocked" : false,
          "lastIntended" : {
            "block" : "0003030200000404070001200100010000000100020100FF140000020100030100000000000000000000000000000000000000000000000081FF04330437043704320432043704370437043704370437043704370437043704370437043704370437074707470744074407440744074407440744040404040404040404045AA5",
            "experiment" : "X2"
          },
          "results" : [
            {
              "early" : { "changes" : [ ], "gap" : null },
              "events" : [ ],
              "experiment" : "X1",
              "intended" : [ ],
              "isEchoed" : true,
              "isRefused" : false,
              "late" : { "changes" : [ ], "gap" : null },
              "sends" : 1,
              "time" : "2026-12-27T01:57:22Z",
              "undo" : null,
              "verdict" : "asExpected"
            },
            {
              "early" : { "changes" : [ ], "gap" : null },
              "events" : [ ],
              "experiment" : "X2",
              "intended" : [ { "after" : 1, "before" : 2, "offset" : 10 } ],
              "isEchoed" : true,
              "isRefused" : false,
              "late" : { "changes" : [ ], "gap" : null },
              "sends" : 1,
              "time" : "2026-12-27T01:57:42Z",
              "undo" : null,
              "verdict" : "ignored"
            }
          ]
        }
        """

    func testTheRealFileOf0110() throws {
        let bench = try ReceiverBench(change: { try Data(Self.realFileOf0110.utf8).write(to: $0.appendingPathComponent(LabStore.fileName)) })
        let store = LabStore(directory: bench.folder.url)
        let memory = store.load()
        // As the page gets it, first from that file and then from the one this version writes in its place.
        func check(_ state: LabStateReply) {
            XCTAssertFalse(state.isLocked)
            XCTAssertEqual(state.concluded.map(\.experiment), [.x1, .x2])
            XCTAssertEqual(state.concluded.map(\.verdict), [.asExpected, .ignored])
            XCTAssertEqual(state.concluded.map(\.time), ["2026-12-27T01:57:22Z", "2026-12-27T01:57:42Z"])
            XCTAssertEqual(state.concluded.map(\.intended), [[], [.init(offset: 10, before: 2, after: 1)]])
        }
        check(bench.monitor.labState())
        XCTAssertFalse(memory.isLocked)
        XCTAssertEqual(memory.lastIntended?.experiment, "X2")
        XCTAssertEqual(memory.lastIntended?.block.count, 256, "128 bytes")
        try store.save(memory)
        XCTAssertNotEqual(try Data(contentsOf: bench.folder.url.appendingPathComponent(LabStore.fileName)), Data(Self.realFileOf0110.utf8), "control: it was written")
        XCTAssertEqual(store.load(), memory)
        check(try ReceiverBench(reusing: bench.folder).monitor.labState())
    }

    func testTheMemoryOfTheLabFailsTowardsLocked() throws {
        for (text, isLocked) in [
            (nil, false), ("", true), ("{", true), ("{}", true), ("null", true), (#"{"isLocked":false,"results":[]}"#, false),
            (#"{"isLocked":true,"results":[]}"#, true), (#"{"isLocked":false,"results":[],"running":"X2"}"#, true),
            (#"{"isLocked":false,"results":[],"running":"X9"}"#, true), (#"{"isLocked":false,"results":[],"runs":[{}]}"#, true),
        ] as [(String?, Bool)] {
            let bench = try ReceiverBench(isRound2Open: true, change: { if let text { try Data(text.utf8).write(to: $0.appendingPathComponent("wireless-lab.json")) } })
            XCTAssertEqual(bench.monitor.labState().isLocked, isLocked, text ?? "none")
            XCTAssertEqual(run(.y1, on: bench), isLocked ? "lab_locked" : nil, text ?? "none")
            XCTAssertEqual(bench.world.writes.count, isLocked ? 0 : 10)
            XCTAssertNil(bench.perform(.lighting(.init(effectId: 10))), "the lighting is not the lab's")
        }
    }

    /// It is locked before the first packet of the undo, and "running" before the first of all.
    func testAnExperimentThatIsCutShortLocks() throws {
        let bench = try bench(for: .y1)
        bench.world.firmware = .zeroedByRead
        var states: [(running: Bool, locked: Bool)] = []
        bench.world.onWrite = { [folder = bench.folder] n in
            guard n == 1 || n == 11, let data = try? Data(contentsOf: folder.url.appendingPathComponent("wireless-lab.json")),
                let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return }
            states.append((file["running"] as? String == "Y1", file["isLocked"] as? Bool == true))
        }
        XCTAssertNil(run(.y1, on: bench))
        XCTAssertEqual(states.map(\.running), [true, true])
        XCTAssertEqual(states.map(\.locked), [false, true])
    }

    /// The frame that came back instead of the echo is in the log and in the journal, and only then.
    func testAnAnswerThatIsNoEchoIsNotedWithItsFrame() throws {
        let refusal = "13 04 8A 00 0E 00 03 03 02 00 00 04 04 07 00 01 20 03 00 EA"
        let different = "13 04 0A 00 0E 00 02 03 02 00 00 04 04 07 00 01 20 03 00 69"
        let job = ReceiverJob.lighting(.init(effectId: 1))
        func reports(_ bench: ReceiverBench) throws -> [String]? {
            let attempts = try XCTUnwrap(try bench.journal().last?["attempts"] as? [[String: Any]])
            return (attempts.first?["packets"] as? [[String: Any]])?.first?["otherReplies"] as? [String]
        }
        let bench = try ReceiverBench()
        bench.world.echo = { $0 == 0 ? [.refusal, .different, .same][$1 - 1] : .same }
        XCTAssertNil(bench.perform(job))
        XCTAssertEqual(bench.world.log.map(\.text).filter { $0.hasPrefix("packet 0: ") }, [
            "packet 0: refusal after 8 ms: \(refusal)", "packet 0: different after 8 ms: \(different)", "packet 0: echo after 8 ms",
        ])
        XCTAssertEqual(try reports(bench), [refusal, different])

        // Echoes, silence and frames that answer nothing leave none.
        let quiet = try ReceiverBench()
        quiet.world.echo = { $0 == 0 && $1 < 3 ? .none : .same }
        XCTAssertNil(quiet.perform(job))
        XCTAssertEqual(try reports(quiet), [])
        XCTAssertEqual(quiet.world.log.map(\.text).filter { $0.hasPrefix("packet 0: ") }, ["packet 0: none after 1000 ms", "packet 0: none after 1000 ms", "packet 0: echo after 8 ms"])
    }
}
