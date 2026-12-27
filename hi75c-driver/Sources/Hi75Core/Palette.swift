/// Where the colours are in the 512-byte palette block.
///
/// MEASURED on model 0xA3 in three dumps (backups 20261225-235937 and 20261226-104447, os-probe
/// 20261226-111741; all three identical): 23 rows of 21 bytes from offset 0, every row the seven
/// factory colours, then 29 bytes that are no colours: `03 00 00 00 00 A3 01` at 483, `5A A5` at 506.
///
/// MEASURED by writing, on the real keyboard over the cable on 2026-12-26: 00FF80 in slot 0 of
/// effect 1 (bytes 21-23) was read back, and effect 1 with colour number 0 then lit up light teal.
/// So for effect 1 the row starts at `21 * e`, and colour number 0 picks slot 0 of that row. The
/// vendor's program does the same on this model (Zetsukae PROTOCOL.md, quoted in
/// research/protocol-survey.md 2.4).
///
/// STILL ASSUMED: that the rows of the other effects follow the same rule, and that colour numbers
/// 1 to 6 pick slots 1 to 6. Colour number 7 is multicolour and has no slot.
enum PaletteLayout {
    static let size = 512
    static let colourSize = 3
    static let slots = 0...6
    static let rowSize = 21
    static let rowCount = 23
    /// Everything that may ever be written. The bytes from here on always stay as read.
    static let colourOffsets = 0..<(rowSize * rowCount)
    static let factoryRow: [UInt8] = [
        0xFF, 0x00, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0x00, // red, green, blue, yellow
        0xFF, 0x00, 0xFF, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, // purple, cyan, white
    ]
    /// What the tail must hold: the six bytes the keyboard also gives as its model, and the end mark.
    static let tailMarks: [Int: [UInt8]] = [483: [0x03, 0x00, 0x00, 0x00, 0x00, 0xA3], 506: [0x5A, 0xA5]]

    static func rowOffsets(_ row: Int) -> Range<Int> { row * rowSize..<(row + 1) * rowSize }

    static func slotOffsets(effect: Int, slot: Int) -> Range<Int> {
        let start = rowOffsets(effect).lowerBound + slot * colourSize
        return start..<start + colourSize
    }

    /// Why these bytes cannot be a whole palette, or nil when nothing speaks against it.
    static func problem(in bytes: [UInt8]) -> LocalizedText? {
        guard bytes.count == size else { return Strings.paletteLength(bytes.count, needed: size) }
        for (offset, mark) in tailMarks.sorted(by: { $0.key < $1.key }) {
            let found = bytes[offset..<offset + mark.count]
            if Array(found) != mark {
                return Strings.paletteMark(at: offset, found: Hex.string(found), wanted: Hex.string(mark))
            }
        }
        // Config reads have come back partly zeroed, so a black row counts as one that was not read.
        if let row = (0..<rowCount).first(where: { bytes[rowOffsets($0)].allSatisfy { $0 == 0 } }) {
            return Strings.paletteBlackRow(row)
        }
        return nil
    }
}

/// A palette that is safe to put on the wire.
///
/// SAFETY: this is the only thing `Transport.writePalette` accepts. It starts from a read of the
/// keyboard in `Session.readValidatedPalette`; the two changes below start from such a one and
/// keep its tail. Keep the initializer private; do not make this type `Decodable`.
public struct ValidatedPalette: Equatable, Sendable {
    public let bytes: [UInt8]

    fileprivate init(checked bytes: [UInt8]) throws {
        if let problem = PaletteLayout.problem(in: bytes) { throw Hi75Error.paletteInvalid(problem) }
        self.bytes = bytes
    }

    func settingColour(effect: Int, slot: Int, rgb: [UInt8]) throws -> ValidatedPalette {
        var bytes = bytes
        bytes.replaceSubrange(PaletteLayout.slotOffsets(effect: effect, slot: slot), with: rgb)
        return try ValidatedPalette(checked: bytes)
    }

    func takingColours(from saved: SavedPalette) throws -> ValidatedPalette {
        let tail = Array(bytes[PaletteLayout.colourOffsets.upperBound...])
        return try ValidatedPalette(checked: saved.bytes[PaletteLayout.colourOffsets] + tail)
    }
}

extension Session {
    func readValidatedPalette() throws -> ValidatedPalette { try ValidatedPalette(checked: readPalette()) }
}

/// A palette from a file. It cannot be written; only its colours can be taken over.
struct SavedPalette: Equatable {
    let bytes: [UInt8]

    init(_ bytes: [UInt8]) throws {
        if let problem = PaletteLayout.problem(in: bytes) { throw Hi75Error.backupInvalid(Strings.palette(problem)) }
        self.bytes = bytes
    }
}

/// The only changes that can be made to the palette.
enum PaletteEdit: Equatable {
    case setColour(effect: Int, slot: Int, rgb: [UInt8])
    /// Puts all saved colours back.
    case restore(SavedPalette)

    var backupReason: BackupReason {
        switch self {
        case .setColour: return .beforePalette
        case .restore: return .beforePaletteRestore
        }
    }

    /// The palette this edit would produce. Pure: nothing is sent.
    func result(from current: ValidatedPalette) throws -> ValidatedPalette {
        switch self {
        case .setColour(let effect, let slot, let rgb):
            try check()
            return try current.settingColour(effect: effect, slot: slot, rgb: rgb)
        case .restore(let saved): return try current.takingColours(from: saved)
        }
    }

    /// Every offset this edit may touch, checked by `DiffGuard`.
    func allowedOffsets() throws -> Set<Int> {
        switch self {
        case .setColour(let effect, let slot, _):
            try check()
            return Set(PaletteLayout.slotOffsets(effect: effect, slot: slot))
        case .restore: return Set(PaletteLayout.colourOffsets)
        }
    }

    private func check() throws {
        guard case .setColour(let effect, let slot, let rgb) = self else { return }
        guard FirmwareEffects.adjustable.contains(effect) else {
            throw Hi75Error.outOfRange(field: Strings.effectField, value: effect, allowed: FirmwareEffects.adjustable)
        }
        guard PaletteLayout.slots.contains(slot) else {
            throw Hi75Error.outOfRange(field: Strings.colourSlotField, value: slot, allowed: Array(PaletteLayout.slots))
        }
        guard rgb.count == PaletteLayout.colourSize else { throw Hi75Error.usage(Strings.colourNeedsThreeBytes) }
    }
}

extension DiffGuard {
    static func check(from current: [UInt8], to result: [UInt8], allowed: Set<Int>) throws {
        guard current.count == result.count else { throw Hi75Error.paletteEditOutOfBounds([]) }
        let stray = current.indices.filter { offset in
            current[offset] != result[offset]
                && !(allowed.contains(offset) && PaletteLayout.colourOffsets.contains(offset))
        }
        guard stray.isEmpty else { throw Hi75Error.paletteEditOutOfBounds(stray) }
    }
}
