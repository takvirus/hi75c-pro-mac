/// The complete set of read commands this tool can send to the keyboard.
///
/// SAFETY: every case is a read. The two write commands are built by
/// `FrameBuilder.configWriteFrame` and `paletteWriteFrame`. `SafetyTests` goes red if either set changes.
public enum ReadCommand: UInt8, CaseIterable, Sendable {
    case model = 0x82
    case config = 0x84
    case palette = 0x8A
}
