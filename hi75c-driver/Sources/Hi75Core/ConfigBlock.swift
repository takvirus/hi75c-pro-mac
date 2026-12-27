/// The 128-byte configuration block, as read from the keyboard.
public struct ConfigBlock: Equatable, Sendable {
    public static let size = 128
    public static let trailerOffset = 126
    static let trailer: [UInt8] = [0x5A, 0xA5]

    public let bytes: [UInt8]

    public init?(_ bytes: [UInt8]) {
        guard bytes.count == Self.size else { return nil }
        self.bytes = bytes
    }

    public subscript(offset: Int) -> UInt8 { bytes[offset] }
    public var tail: [UInt8] { Array(bytes[Self.trailerOffset...]) }
    public var hasValidTrailer: Bool { tail == Self.trailer }
    public var effectID: UInt8 { bytes[ConfigField.effectID] }

    public func changes(to after: ConfigBlock) -> [ByteChange] {
        bytes.indices.compactMap { i in
            bytes[i] == after[i] ? nil : ByteChange(offset: i, before: bytes[i], after: after[i])
        }
    }
}

public struct ByteChange: Codable, Equatable, Sendable {
    public let offset: Int
    public let before: UInt8
    public let after: UInt8

    public init(offset: Int, before: UInt8, after: UInt8) {
        self.offset = offset
        self.before = before
        self.after = after
    }

    var text: String { "cfg[\(offset)] \(Hex.byte(before)) → \(Hex.byte(after))" }
}
