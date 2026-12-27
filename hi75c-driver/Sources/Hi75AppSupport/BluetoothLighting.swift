import Foundation
import Hi75Core

/// Everything that may hand a block to `BluetoothWriter`, and on what terms. This table is all there is.
///
/// SAFETY: always all ten packets, in order. `BluetoothReadyTarget` holds every block against these
/// terms before it gives out a packet, and `SafetyTests` goes red for an order it does not know.
public enum BluetoothOrder: String, CaseIterable, Codable, Sendable {
    /// The two experiments of the Lab tab.
    case b1 = "B1"
    case b2 = "B2"
    /// A change on the Lighting tab.
    case lighting

    struct Terms: Equatable {
        let packets: [Int]
        /// Where the packets of its block may come from.
        let origins: Set<BluetoothBlock.Origin>
        /// The offsets that may differ from what is in the keyboard.
        let mayChange: Set<Int>
        /// Whether byte 14 counts when a packet that was read is held against the block.
        let isLinkFlagCompared: Bool
    }

    static let table: [BluetoothOrder: Terms] = [
        .b1: Terms(packets: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], origins: [.bluetooth, .carried], mayChange: [], isLinkFlagCompared: true),
        .b2: Terms(packets: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], origins: [.bluetooth, .carried], mayChange: [10], isLinkFlagCompared: true),
        .lighting: Terms(
            packets: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], origins: [.known], mayChange: Set([9, 10]).union(58...93), isLinkFlagCompared: false),
    ]

    var terms: Terms { Self.table[self]! }

    init(_ experiment: BluetoothExperiment) {
        switch experiment {
        case .b1: self = .b1
        case .b2: self = .b2
        }
    }
}

/// How a write over Bluetooth ended: of an experiment, or of a change of the lighting.
public enum BluetoothEnd: Equatable, Sendable, Encodable {
    case experiment(BluetoothVerdict)
    case lighting(BluetoothLightingOutcome)

    var name: String {
        switch self {
        case .experiment(let verdict): return verdict.rawValue
        case .lighting(let outcome): return outcome.rawValue
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(name)
    }
}

protocol BluetoothEnding { var end: BluetoothEnd { get } }

extension BluetoothVerdict: BluetoothEnding { var end: BluetoothEnd { .experiment(self) } }
extension BluetoothLightingOutcome: BluetoothEnding { var end: BluetoothEnd { .lighting(self) } }

/// How a change of the lighting ended. The raw values are stored, and the page has a text for each;
/// never rename one.
public enum BluetoothLightingOutcome: String, Codable, CaseIterable, Sendable {
    /// Confirmed, and every packet with a change in it was read back as sent.
    case applied
    /// Confirmed, and a packet with a change in it was not read back, or nothing was, as the keys were in
    /// use; what was read is right. The reads before the next write tell whether it took.
    case sent
    /// Confirmed, and the old settings are still there.
    case notApplied
    /// It stopped before the last packet, and nothing that was read is other than it was.
    case notConfirmed
    /// Something was read that is neither, but only where the owner can change it on the keyboard itself.
    /// What the app knows is out of date.
    case changed
    /// Nobody knows which settings are in the keyboard. Only a whole read over 2.4G tells.
    case held
    /// Something was read that is neither, where nothing explains it, or the new settings before the last
    /// packet went out. Nothing is written over Bluetooth any more.
    case unexpected

    /// Whether the keyboard has the new settings, as far as anyone can tell.
    var isDone: Bool { self == .applied || self == .sent }

    /// The packets in which the two blocks differ.
    static func touched(from before: [UInt8], to intended: [UInt8]) -> Set<Int> {
        Set(ReceiverBlock.changes(from: before, to: intended).map { $0.offset / WirelessFrame.maxPayload })
    }

    private static func isNew(_ packet: BluetoothRun.Read.Packet, _ intended: [UInt8]) -> Bool {
        ReceiverBlock.bytes(ofHex: packet.payload).map { BluetoothKnown.isSame($0, as: intended, inPacket: packet.index) } ?? false
    }

    /// Whether it differs from what was sent, if at all, only where the owner can change it on the keyboard.
    private static func hasNoStrays(_ packet: BluetoothRun.Read.Packet, _ intended: [UInt8]) -> Bool {
        let range = ReceiverTarget.range(ofPacket: packet.index)
        guard let payload = ReceiverBlock.bytes(ofHex: packet.payload), payload.count == range.count else { return false }
        var block = intended
        block.replaceSubrange(range, with: payload)
        return BluetoothKnown.strays(from: intended, to: block).isEmpty
    }

    /// Whether another read could tell nothing more.
    static func isSettled(before: [UInt8], intended: [UInt8], reads: [[BluetoothRun.Read.Packet]]) -> Bool {
        let seen = reads.flatMap { $0 }
        return BluetoothReadyTarget.mustArrive.isSubset(of: seen.map(\.index))
            && touched(from: before, to: intended).allSatisfy { index in seen.last { $0.index == index }.map { isNew($0, intended) } == true }
    }

    /// `sent`: the packets that went out; `isEchoed`: every one of them came back as it was sent;
    /// `isUnanswered`: one of them got no answer at all. `reads`: the packets each read brought, in order,
    /// for every request that went out; none did if the keys were in use.
    static func of(
        before: [UInt8], intended: [UInt8], sent: [Int], isEchoed: Bool, isUnanswered: Bool, reads: [[BluetoothRun.Read.Packet]]
    ) -> BluetoothLightingOutcome {
        let seen = reads.flatMap { $0 }
        let isLastSent = sent.contains(PartialWirelessConfig.packetCount - 1)
        guard seen.allSatisfy({ hasNoStrays($0, intended) }) else { return .unexpected }
        // Before the last packet went out there can be no new settings.
        guard isLastSent || seen.allSatisfy({ isNew($0, before) || !isNew($0, intended) }) else { return .unexpected }
        // Asked and not answered, or never known whether it was there to answer.
        let isSilent = reads.isEmpty ? isUnanswered : BluetoothReadyTarget.mustArrive.isDisjoint(with: seen.map(\.index))
        guard !isSilent, !isLastSent || isEchoed else { return .held }
        // It may still show the old settings at first, but having shown others it has to be the new ones
        // from then on.
        let firstNew = seen.firstIndex { !isNew($0, before) } ?? seen.endIndex
        guard seen[firstNew...].allSatisfy({ isNew($0, intended) }) else { return .changed }
        guard isLastSent else { return .notConfirmed }
        if isSettled(before: before, intended: intended, reads: reads) { return .applied }
        let isOldSeen = !touched(from: before, to: intended).isDisjoint(with: seen.map(\.index))
        return firstNew == seen.endIndex && isOldSeen ? .notApplied : .sent
    }
}

/// The newest change of the lighting. Kept in `bluetooth-write.json`, and shown by the page.
public struct BluetoothLightingRun: Codable, Equatable, Sendable {
    public let time: String
    public let intended: [ByteChange]
    public let outcome: BluetoothLightingOutcome
}

/// After an unclear end: what was there, and what was sent. The next whole read has to be one of the two.
struct BluetoothUnclearEnd: Codable, Equatable {
    let time: String
    let before: String
    let target: String
}

/// A whole read after a change of the lighting differs where nothing explains it. The settings that were
/// read are taken as they are, and the owner is asked before anything is written from them.
public struct BluetoothReview: Codable, Equatable, Sendable {
    public let readAt: String
    /// From what the app last knew to what was read.
    public let changes: [ByteChange]
}

/// Why the lighting was not changed over Bluetooth; for the rest see `BluetoothRefusal`.
enum BluetoothLightingRefusal: Error, CaseIterable {
    case off, held, review, nothingKnown, stale, gameMode, otherKeyboard, keysInUse, notAnswering, nothingToReview

    var failure: BridgeFailure {
        switch self {
        case .off: return BridgeFailure(code: "bluetooth_lighting_off", message: AppStrings.bluetoothLightingOff)
        case .held: return BridgeFailure(code: "bluetooth_lighting_held", message: AppStrings.bluetoothLightingHeld)
        case .review: return BridgeFailure(code: "bluetooth_lighting_review", message: AppStrings.bluetoothLightingReview)
        case .nothingKnown: return BridgeFailure(code: "bluetooth_lighting_nothing_known", message: AppStrings.bluetoothLightingNothingKnown)
        case .stale: return BridgeFailure(code: "bluetooth_lighting_stale", message: AppStrings.bluetoothLightingStale)
        case .gameMode: return BridgeFailure(code: "bluetooth_lighting_game_mode", message: AppStrings.bluetoothLightingGameMode)
        case .otherKeyboard: return BridgeFailure(code: "bluetooth_lighting_other_keyboard", message: AppStrings.bluetoothLightingOtherKeyboard)
        case .keysInUse: return BridgeFailure(code: "bluetooth_lighting_keys_in_use", message: AppStrings.bluetoothLightingKeysInUse)
        case .notAnswering: return BridgeFailure(code: "bluetooth_lighting_not_answering", message: AppStrings.bluetoothNotAnswering)
        case .nothingToReview: return BridgeFailure(code: "bluetooth_lighting_nothing_to_review", message: AppStrings.bluetoothLightingNothingToReview)
        }
    }
}

/// Not a failure: the keyboard has these settings already, and nothing was sent.
struct BluetoothLightingUnchanged: Error {}

/// The answer to a change of the lighting.
public struct BluetoothLightingAnswer: Codable, Equatable, Sendable {
    /// Nothing was sent, as there was nothing to change. What `wireless` says of the last change is then
    /// about an earlier one.
    public let isUnchanged: Bool
    public let wireless: WirelessStateReply
}

/// What the page gets about the lighting over Bluetooth.
public struct BluetoothLightingReply: Codable, Equatable, Sendable {
    /// What stands in the way, the first of them; `ready`: nothing. The page has a text for each.
    public enum State: String, Codable, CaseIterable, Sendable {
        case ready, locked, unsaved, held, review, none, stale
        case gameMode = "game_mode"
    }

    public struct Known: Codable, Equatable, Sendable {
        /// `receiver` or `bluetooth`.
        public let source: String
        public let at: String
        public let config: WirelessStateReply.Config
    }

    public let isOn: Bool
    /// The lighting can be changed now: allowed, on Bluetooth, and nothing in the way.
    public let isWritable: Bool
    public let state: State
    @Nullable public var known: Known?
    @Nullable public var last: BluetoothLightingRun?
    /// The bytes nobody can explain, for `review` and `locked`.
    public let changes: [ByteChange]

    /// When there is no reader, as in a check.
    static let off = BluetoothLightingReply(isOn: false, isWritable: false, state: .none, known: nil, last: nil, changes: [])
}
