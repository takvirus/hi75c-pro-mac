import Foundation
import Hi75Core

// The way of a config block over Bluetooth, from the packets that were read to the packets that are
// written. Every type here can only be made from the one before it:
//
//   census reads → BluetoothGathering ┐
//   whole read over 2.4G → BluetoothCarrier ┴→ BluetoothBlock → BluetoothTarget → BluetoothReadyTarget → BluetoothPacket
//                          BluetoothKnown ┘
//
// SAFETY: over Bluetooth packets 3 and 7 never came in, so no block is ever read whole there, and this
// one is put together from two links. That is on the never-send list of research/wireless-write-study.md
// (section 12). The owner took that risk for the orders of `BluetoothOrder` and for nothing else. So the
// types are not those of the receiver, neither can stand in for the other, and the initializers that
// matter are `fileprivate`; see `SafetyTests`.

/// One moment by both clocks: the time of day can be set back, and the other one stops while the Mac sleeps.
struct Moment: Equatable {
    let date: Date
    let uptime: TimeInterval

    /// How long ago `earlier` was, by the clock that says more. Without end if it was not earlier.
    func seconds(since earlier: Moment) -> TimeInterval {
        let (byDate, byUptime) = (date.timeIntervalSince(earlier.date), uptime - earlier.uptime)
        return byDate < 0 || byUptime < 0 ? .infinity : max(byDate, byUptime)
    }

    /// Whether both clocks say about the same of the time since: the Mac did not sleep.
    func isAwake(since earlier: Moment) -> Bool { abs(date.timeIntervalSince(earlier.date) - (uptime - earlier.uptime)) < 1 }
}

/// What the plain reads of the census brought over one Bluetooth connection, lately.
struct BluetoothGathering {
    static let window: TimeInterval = 15 * 60

    private struct Read {
        let at: Moment
        let sentAt: TimeInterval
        let parts: [(index: Int, payload: [UInt8])]
    }

    let connectionID: UInt64
    private var reads: [Read] = []

    init(connectionID: UInt64) { self.connectionID = connectionID }

    mutating func add(_ read: WirelessReading.BluetoothConfig, at moment: Moment) {
        reads.append(Read(at: moment, sentAt: read.sentAt, parts: read.packets.map { ($0.packet.index, $0.packet.payload) }))
    }

    /// Lets go of what is too old.
    mutating func forget(at now: Moment) { reads.removeAll { now.seconds(since: $0.at) > Self.window } }

    var count: Int { reads.count }
    /// When the request of the newest read went out.
    var newestSentAt: TimeInterval? { reads.last?.sentAt }

    /// The reads a packet came in.
    func seen(_ index: Int) -> Int { reads.count { $0.parts.contains { $0.index == index } } }

    /// The different contents it had. One sighting counts as much as many.
    fileprivate func contents(of index: Int) -> [[UInt8]] {
        var found: [[UInt8]] = []
        for part in reads.flatMap(\.parts) where part.index == index && !found.contains(part.payload) { found.append(part.payload) }
        return found
    }
}

/// A whole read over the receiver, made in this run of the app: a `ReceiverBlock` cannot be loaded from
/// a file. `BluetoothDesk` lets go of it when the keyboard may have been changed by any way it knows of.
struct BluetoothCarrier {
    static let maxAge: TimeInterval = 60 * 60

    let block: ReceiverBlock
    let readAt: Moment

    init(_ block: ReceiverBlock, readAt date: Date) {
        self.block = block
        readAt = Moment(date: date, uptime: block.endedAt)
    }
}

/// Why there is no block to write. The page has a text for each.
public struct BluetoothProblem: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        // What was gathered:
        /// Nothing in the last fifteen minutes.
        case noReads = "no_reads"
        /// It was let go because a key was used since.
        case keysUsed = "keys_used"
        /// The same, because the keyboard went away and maybe came back.
        case reconnected
        /// These never came.
        case missing
        /// These came with more than one content.
        case unsteady
        /// These are not what the receiver read.
        case differs
        /// Byte 14 does not say Bluetooth.
        case linkFlag = "link_flag"
        // The whole read over the receiver:
        case receiverNever = "receiver_never"
        case receiverOld = "receiver_old"
        /// The cable was in since.
        case receiverCable = "receiver_cable"
        /// The app did not look for the cable all the time since.
        case receiverUnwatched = "receiver_unwatched"
        /// Something was written since.
        case receiverWritten = "receiver_written"
    }

    public let kind: Kind
    /// The packets it is about; none for the others.
    public let packets: [Int]

    init(_ kind: Kind, _ packets: [Int] = []) { (self.kind, self.packets) = (kind, packets) }
}

/// In place of something that was let go, or never there: why.
struct BluetoothLoss: Error, Equatable { let kind: BluetoothProblem.Kind }

/// The 128 bytes of the settings: eight packets as they came over Bluetooth, and two from the receiver;
/// or all ten as they are known.
struct BluetoothBlock: Equatable {
    enum Origin: String, Codable {
        case bluetooth, carried
        /// From `BluetoothKnown`, and then all ten are.
        case known
    }

    /// The only packets that may come from the receiver. They were never seen over Bluetooth.
    static let mayBeCarried: Set<Int> = [3, 7]
    static let linkFlagOffset = 14
    static let bluetoothFlag: UInt8 = 2

    struct Gathered: Equatable {
        let connectionID: UInt64
        let at: TimeInterval
    }

    let bytes: [UInt8]
    /// Of each packet.
    let origins: [Origin]
    /// Where it was gathered, and when the newest read it was gathered from began: a key used after that
    /// may have changed a setting. Nil for a known block, which was not gathered.
    let gathered: Gathered?

    private init(bytes: [UInt8], origins: [Origin], gathered: Gathered?) {
        (self.bytes, self.origins, self.gathered) = (bytes, origins, gathered)
    }

    /// For a change of the lighting, and nothing else: see `BluetoothOrder`.
    static func of(_ known: BluetoothKnown) -> BluetoothBlock {
        BluetoothBlock(bytes: known.bytes, origins: Array(repeating: .known, count: PartialWirelessConfig.packetCount), gathered: nil)
    }

    /// The block, or everything that speaks against it. Each packet that was seen, were it only once,
    /// has to be what the receiver read, but for the byte that tells the link.
    static func make(
        from gathering: Result<BluetoothGathering, BluetoothLoss>, _ carrier: Result<BluetoothCarrier, BluetoothLoss>, at now: Moment
    ) -> Result<BluetoothBlock, Obstacles> {
        var problems: [BluetoothProblem] = []
        func note(_ kind: BluetoothProblem.Kind, _ packets: [Int]) { if !packets.isEmpty { problems.append(.init(kind, packets)) } }
        let all = Array(0..<PartialWirelessConfig.packetCount)
        var contents: [[[UInt8]]] = all.map { _ in [] }
        switch gathering {
        case .failure(let loss): problems.append(.init(loss.kind))
        case .success(var gathering):
            gathering.forget(at: now)
            contents = all.map(gathering.contents)
            if gathering.count == 0 { problems.append(.init(.noReads)) } else {
                note(.missing, all.filter { contents[$0].isEmpty && !mayBeCarried.contains($0) })
            }
        }
        note(.unsteady, all.filter { contents[$0].count > 1 })
        let (flagPacket, flagByte) = linkFlagOffset.quotientAndRemainder(dividingBy: WirelessFrame.maxPayload)
        note(.linkFlag, contents[flagPacket].contains { $0[flagByte] != bluetoothFlag } ? [flagPacket] : [])
        var whole: [UInt8] = []
        switch carrier {
        case .failure(let loss): problems.append(.init(loss.kind))
        case .success(let carrier):
            whole = carrier.block.bytes
            if now.seconds(since: carrier.readAt) > BluetoothCarrier.maxAge { problems.append(.init(.receiverOld)) }
            note(.differs, all.filter { index in
                let range = ReceiverTarget.range(ofPacket: index)
                return contents[index].contains { seen in
                    ReceiverBlock.changes(from: Array(whole[range]), to: seen).contains { range.lowerBound + $0.offset != linkFlagOffset }
                }
            })
        }
        guard problems.isEmpty, case .success(let gathering) = gathering, let gatheredAt = gathering.newestSentAt else { return .failure(.init(problems: problems)) }
        let bytes = all.flatMap { contents[$0].first ?? Array(whole[ReceiverTarget.range(ofPacket: $0)]) }
        return .success(BluetoothBlock(
            bytes: bytes, origins: contents.map { $0.isEmpty ? .carried : .bluetooth },
            gathered: .init(connectionID: gathering.connectionID, at: gatheredAt)))
    }

    struct Obstacles: Error, Equatable { let problems: [BluetoothProblem] }

    func payload(of index: Int) -> [UInt8] { Array(bytes[ReceiverTarget.range(ofPacket: index)]) }
}

/// What is to be sent: the block as it is, or with a change. For an experiment it is made before the
/// owner is asked, so that what they see is what goes out. It gives out no packets yet.
struct BluetoothTarget {
    static let effectOffset = 10

    let block: BluetoothBlock
    let bytes: [UInt8]

    init(_ block: BluetoothBlock) { (self.block, bytes) = (block, block.bytes) }

    /// `edit` has a guard of its own, in `ReceiverEditing`. Here, whatever it did, only the effect may
    /// differ, and the new one has to be one that Fn + \ gets to as well.
    init(_ block: BluetoothBlock, effect edit: ([UInt8]) throws -> [UInt8]) throws {
        let after = try edit(block.bytes)
        let changed = ReceiverBlock.changes(from: block.bytes, to: after).map(\.offset)
        guard after.count == block.bytes.count, changed == [Self.effectOffset],
            ReceiverEditing.ordinaryEffects.contains(Int(after[Self.effectOffset]))
        else { throw Hi75Error.editOutOfBounds(changed) }
        (self.block, bytes) = (block, after)
    }

    /// A change of the lighting on a known block. As above, `edit` has a guard of its own. 18 is kept out
    /// at both ends: it holds a flag in another byte.
    init(_ known: BluetoothKnown, lighting edit: ([UInt8]) throws -> [UInt8]) throws {
        let after = try edit(known.bytes)
        let changed = ReceiverBlock.changes(from: known.bytes, to: after).map(\.offset)
        guard after.count == known.bytes.count, Set(changed).isSubset(of: BluetoothOrder.lighting.terms.mayChange),
            [known.bytes, after].allSatisfy({ ReceiverEditing.ordinaryEffects.contains(Int($0[Self.effectOffset])) })
        else { throw Hi75Error.editOutOfBounds(changed) }
        (block, bytes) = (.of(known), after)
    }

    var intended: [ByteChange] { ReceiverBlock.changes(from: block.bytes, to: bytes) }
}

/// A target whose block was held against the keyboard once more, right before it is written.
struct BluetoothReadyTarget {
    /// These come with nearly every read, and hold the effect, so they have to come now.
    static let mustArrive: Set<Int> = [0, 1]

    private let target: BluetoothTarget

    /// `fresh`: the reads made just now. Whatever came has to be what the block says.
    init(_ target: BluetoothTarget, for order: BluetoothOrder, fresh: [WirelessReading.BluetoothConfig]) throws {
        let terms = order.terms
        let changed = Set(target.intended.map(\.offset))
        guard changed.isSubset(of: terms.mayChange), Set(target.block.origins).isSubset(of: terms.origins) else {
            throw Hi75Error.editOutOfBounds(changed.sorted())
        }
        let packets = fresh.flatMap(\.packets).map(\.packet)
        guard packets.allSatisfy({
            terms.isLinkFlagCompared ? $0.payload == target.block.payload(of: $0.index) : BluetoothKnown.isSame($0.payload, as: target.block.bytes, inPacket: $0.index)
        }) else { throw BluetoothRefusal.changed }
        guard Self.hasAll(fresh) else { throw BluetoothRefusal.notAnswering }
        self.target = target
    }

    static func hasAll(_ reads: [WirelessReading.BluetoothConfig]) -> Bool { mustArrive.isSubset(of: reads.flatMap(\.packets).map(\.packet.index)) }

    func packet(_ index: Int) -> BluetoothPacket { BluetoothPacket(index: index, payload: target.bytes[ReceiverTarget.range(ofPacket: index)]) }
}

/// One frame of a config write over Bluetooth, the same as over the receiver.
public struct BluetoothPacket: Equatable, Sendable {
    public let index: Int
    public let frame: [UInt8]

    fileprivate init(index: Int, payload: ArraySlice<UInt8>) {
        self.index = index
        frame = ReceiverPacket.frame(index: index, payload: payload)
    }

    func answer(in reply: [UInt8]) -> ReceiverPacket.Answer? { ReceiverPacket.answer(in: reply, to: frame, index: index) }
}
