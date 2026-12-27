/// What the firmware itself does with the effect number, measured on model 0xA3 on 2026-12-26
/// by watching the config while Fn + \ was pressed: research/fn-cycle-watch-20261226.log.
enum FirmwareEffects {
    /// Every effect there is, in the order Fn + \ goes through them; after the last one it starts
    /// over. 9 and 14 are never visited, and do not exist: the keyboard accepts and keeps those
    /// numbers, but its light goes dark. The web UI's check.mjs reads this line.
    static let fnCycle: [Int] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 15, 16, 17, 18]

    /// The effects with a brightness, speed and colour of their own.
    static let adjustable = fnCycle.filter { $0 != off }

    /// The effects that choose their own colours, by the vendor's table (research/leobog-one-study.md,
    /// section 3). The web UI's check.mjs compares this line with its own list.
    static let withoutColour: [Int] = [3, 15, 16, 17]

    /// The effects whose seven colours the app shows and changes. Not `customFlagEffect`, the game
    /// mode: the vendor's table has no word on its colours.
    static let withOwnColours = adjustable.filter { !withoutColour.contains($0) && $0 != customFlagEffect }

    /// The light is off. This one has no brightness, speed or colour.
    static let off = 0

    /// The firmware sets this byte to 1 when it enters `customFlagEffect` and to 0 when it leaves.
    static let customFlagOffset = 9
    static let customFlagEffect = 18

    static func customFlag(for effect: UInt8) -> UInt8 { Int(effect) == customFlagEffect ? 1 : 0 }
}
