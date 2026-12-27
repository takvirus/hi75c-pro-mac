/// A config block that is safe to put on the wire: exactly 128 bytes ending in `5A A5`.
///
/// SAFETY: this is the only thing `Transport.writeConfig` accepts, so a short, zero-filled or
/// garbled block cannot be sent. Keep the failable initializers the only way in; in
/// particular do not make this type `Decodable`, which would bypass them.
public struct ValidatedConfig: Equatable, Sendable {
    public let block: ConfigBlock

    public init?(_ block: ConfigBlock) {
        guard block.hasValidTrailer else { return nil }
        self.block = block
    }

    public init?(_ bytes: [UInt8]) {
        guard let block = ConfigBlock(bytes) else { return nil }
        self.init(block)
    }

    public var bytes: [UInt8] { block.bytes }
    public var effectID: UInt8 { block.effectID }
    public subscript(offset: Int) -> UInt8 { block[offset] }
}
