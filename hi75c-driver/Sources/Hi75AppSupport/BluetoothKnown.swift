import Foundation
import Hi75Core

/// The 128 bytes the app knows to be in the keyboard, and where it knows them from. A change of the
/// lighting over Bluetooth is made from these, as the settings never arrive whole there.
///
/// SAFETY: there are two sources and no other: a whole read over the 2.4G receiver, and a write of the
/// lighting over Bluetooth that ended well. Its file only brings back what one of them made. A block
/// that was read over the cable is none: written over the air, such a block is what broke a keyboard of
/// this family (research/wireless-write-study.md, section 12). So any sight of the cable ends it, and
/// what single packets bring over Bluetooth is held against it and never put into it. `SafetyTests`
/// pins who makes one.
///
/// A known limit: a whole read over the receiver does not say which keyboard it came from. If it was
/// another one than the keyboard on Bluetooth, only the reads before the write can tell, and they are
/// sure to bring packets 0 and 1 alone. Two keyboards that are the same there are taken for one.
struct BluetoothKnown: Equatable {
    /// The raw values are stored, and the page has a text for each; never rename one.
    enum Source: String, Codable, CaseIterable { case receiver, bluetooth }

    /// What the owner can change on the keyboard itself, what this app writes, and the byte that tells
    /// the link. 56…93 are the slots of the effects 0 to 18.
    static let expectedOffsets = Set([3, 9, 10, BluetoothBlock.linkFlagOffset, 24, 26, 27]).union(56...93)

    /// As they are over Bluetooth: byte 14 says so.
    let bytes: [UInt8]
    let source: Source
    let at: Date
    /// Which keyboard it is, as far as the system tells. Nil until it was written to over Bluetooth: the
    /// receiver says nothing about the keyboard behind it.
    fileprivate(set) var keyboard: String?
    /// Writes over Bluetooth since the last whole read, however they ended.
    fileprivate(set) var writes = 0
    /// Something else was read over Bluetooth since: a setting was changed on the keyboard itself.
    fileprivate(set) var isStale = false

    /// The first source.
    init(_ block: ReceiverBlock, at date: Date) {
        self.init(bytes: block.bytes, source: .receiver, at: date, keyboard: nil)
    }

    /// The second. `target`: what was sent, whole and confirmed, with nothing read since that speaks against it.
    func replaced(by target: BluetoothTarget, at date: Date, on keyboard: String?) -> BluetoothKnown {
        var known = BluetoothKnown(bytes: target.bytes, source: .bluetooth, at: date, keyboard: keyboard)
        known.writes = writes + 1
        return known
    }

    fileprivate init(bytes: [UInt8], source: Source, at date: Date, keyboard: String?) {
        var bytes = bytes
        bytes[BluetoothBlock.linkFlagOffset] = BluetoothBlock.bluetoothFlag
        (self.bytes, self.source, at, self.keyboard) = (bytes, source, date, keyboard)
    }

    /// A write that did not take, or may not have.
    func written(on keyboard: String?) -> BluetoothKnown {
        var known = self
        known.writes += 1
        known.keyboard = keyboard
        return known
    }

    func outdated() -> BluetoothKnown {
        var known = self
        known.isStale = true
        return known
    }

    /// Whether every packet that came in one read is what this says.
    func agrees(with read: WirelessReading.BluetoothConfig) -> Bool {
        read.packets.allSatisfy { Self.isSame($0.packet.payload, as: bytes, inPacket: $0.packet.index) }
    }

    /// But for the byte that tells the link.
    static func isSame(_ payload: [UInt8], as block: [UInt8], inPacket index: Int) -> Bool {
        let range = ReceiverTarget.range(ofPacket: index)
        return payload.count == range.count
            && ReceiverBlock.changes(from: Array(block[range]), to: payload).allSatisfy { range.lowerBound + $0.offset == BluetoothBlock.linkFlagOffset }
    }

    /// Where `read` is not as it was to be, and nothing the owner or this app does explains it.
    static func strays(from block: [UInt8], to read: [UInt8]) -> [ByteChange] {
        ReceiverBlock.changes(from: block, to: read).filter { !expectedOffsets.contains($0.offset) }
    }
}

/// `bluetooth-known.json` in the support folder.
final class BluetoothKnownStore: Sendable {
    static let fileName = WirelessSettingsFile.name

    private struct File: Codable {
        /// Two digits a byte. Nil: nothing is known.
        var block: String?
        var source: BluetoothKnown.Source?
        var at: Date?
        var keyboard: String?
        var writes: Int?
        var isStale: Bool?
    }

    private let directory: URL
    private var url: URL { directory.appendingPathComponent(Self.fileName) }

    init(directory: URL) { self.directory = directory }

    /// Anything missing or wrong in the file is the same as no file: nothing is known.
    func load() -> BluetoothKnown? {
        guard let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data),
            let text = file.block, let bytes = ReceiverBlock.bytes(ofHex: text), bytes.count == ReceiverBlock.size,
            bytes.suffix(2) == ReceiverBlock.trailer, bytes[BluetoothBlock.linkFlagOffset] == BluetoothBlock.bluetoothFlag,
            let source = file.source, let at = file.at, let writes = file.writes, writes >= 0, let isStale = file.isStale
        else { return nil }
        var known = BluetoothKnown(bytes: bytes, source: source, at: at, keyboard: file.keyboard)
        known.writes = writes
        known.isStale = isStale
        return known
    }

    /// Throws if it cannot be saved. Then the older file, which may allow more, is gone as well, if
    /// that is possible: no file is the same as nothing known.
    func save(_ known: BluetoothKnown?) throws {
        do { try write(known) } catch {
            WirelessSettingsFile.remove(in: directory)
            throw error
        }
    }

    private func write(_ known: BluetoothKnown?) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let file = known.map {
            File(block: ReceiverBlock.hex($0.bytes), source: $0.source, at: $0.at, keyboard: $0.keyboard, writes: $0.writes, isStale: $0.isStale)
        } ?? File()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(file).write(to: url, options: .atomic)
    }
}
