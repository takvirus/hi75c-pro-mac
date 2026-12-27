/// A link to the keyboard. It can run a `ReadCommand` or write a `ValidatedConfig` or a
/// `ValidatedPalette`, nothing else; there is deliberately no way to pass a raw command byte or a raw frame.
public protocol Transport: AnyObject {
    /// Returns the raw reply, exactly as many bytes as the device sent (never padded).
    func read(_ cmd: ReadCommand) throws -> [UInt8]

    /// Sends the block and returns without checking the result. Only `ConfigWriter` may call
    /// this: it makes the backup, waits for the keyboard to settle and verifies.
    func writeConfig(_ block: ValidatedConfig) throws

    /// Likewise; only `PaletteWriter` may call this.
    func writePalette(_ palette: ValidatedPalette) throws
}
