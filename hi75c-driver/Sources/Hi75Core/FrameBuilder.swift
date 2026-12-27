/// Builds the only three kinds of frame this tool sends: a read request, a config write and a
/// palette write.
///
/// SAFETY: every number in this file is pinned by `SafetyTests`, because this is the only
/// place a new command could be introduced.
public enum FrameBuilder {
    public static let reportID: UInt8 = 0x06
    public static let frameLength = 520
    public static let headerLength = 8

    /// Request parameters that vary by command: `sub` and the little-endian data length.
    static func parameters(_ cmd: ReadCommand) -> (sub: UInt8, lengthLow: UInt8, lengthHigh: UInt8) {
        switch cmd {
        case .model: return (sub: 0x01, lengthLow: 0x06, lengthHigh: 0x00)
        case .config: return (sub: 0x00, lengthLow: 0x80, lengthHigh: 0x00)
        case .palette: return (sub: 0x00, lengthLow: 0x00, lengthHigh: 0x02)
        }
    }

    static func payloadLength(_ cmd: ReadCommand) -> Int {
        let p = parameters(cmd)
        return Int(p.lengthLow) | Int(p.lengthHigh) << 8
    }

    public static func readFrame(_ cmd: ReadCommand) -> [UInt8] {
        let p = parameters(cmd)
        let header: [UInt8] = [
            reportID, cmd.rawValue, p.sub, 0x00,
            0x01, // page count
            0x00, // page index
            p.lengthLow, p.lengthHigh,
        ]
        return header + [UInt8](repeating: 0, count: frameLength - header.count)
    }

    /// The write counterpart of `ReadCommand.config`; same header, followed by the block.
    public static func configWriteFrame(_ block: ValidatedConfig) -> [UInt8] {
        let header: [UInt8] = [
            reportID,
            0x04, // write config
            0x00, 0x00,
            0x01, // page count
            0x00, // page index
            0x80, 0x00, // data length
        ]
        let used = header + block.bytes
        return used + [UInt8](repeating: 0, count: frameLength - used.count)
    }

    /// The write counterpart of `ReadCommand.palette`; the block fills the frame, so there is one
    /// page. Sources, all in research/protocol-survey.md: charles `set_palette` (lines 275-277)
    /// through `_pack` (lines 138-145), and the vendor's program as captured by Zetsukae (500-511).
    /// The end mark `5A A5` is unclear: Zetsukae says that every written block ends with it (line
    /// 122), charles sends the block as it was read. This keyboard's own block has it at 506, not at
    /// the end, and it goes out as it was read.
    public static func paletteWriteFrame(_ palette: ValidatedPalette) -> [UInt8] {
        let header: [UInt8] = [
            reportID,
            0x0A, // write palette
            0x00, 0x00,
            0x01, // page count
            0x00, // page index
            0x00, 0x02, // data length
        ]
        return header + palette.bytes
    }
}
