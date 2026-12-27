import Foundation

/// The colours the page may see and change. Each method below makes one kind of `PaletteEdit`;
/// `SafetyTests.testWhatThePageCanDoToThePaletteIsPinned` lists them.
extension Controller {
    /// Stores a colour in one slot of an effect and makes the effect use that slot. These are two
    /// writes, each backed up and verified by its own writer; `colourNotSelected` means that the
    /// first is in the keyboard and the second is not.
    public func setPaletteColour(effectId: Int, slot: Int, rgb: String) throws -> StateReply {
        guard let colour = Hex.parse(rgb), colour.count == PaletteLayout.colourSize else {
            throw Hi75Error.invalidParams(Strings.needsHexDigits("rgb", 6))
        }
        return try withDeviceForWriting { transport in
            // Known beforehand to stop the second write, so it must stop the first as well.
            guard calibrationStore.load() != nil else { throw Hi75Error.notCalibrated }
            _ = try change(.setColour(effect: Self.effectWithOwnColours(effectId), slot: slot, rgb: colour), on: transport)
            do { return try apply(.lighting(effect: effectId, color: slot), to: transport) } catch {
                throw Hi75Error.colourNotSelected(LocalizedText(describing: error))
            }
        }
    }

    /// Puts the factory colour back into one slot.
    public func resetPaletteColour(effectId: Int, slot: Int) throws -> StateReply {
        guard PaletteLayout.slots.contains(slot) else {
            throw Hi75Error.outOfRange(field: Strings.colourSlotField, value: slot, allowed: Array(PaletteLayout.slots))
        }
        let factory = Array(PaletteLayout.factoryRow[PaletteLayout.slotOffsets(effect: 0, slot: slot)])
        return try withDeviceForWriting { transport in
            try change(.setColour(effect: Self.effectWithOwnColours(effectId), slot: slot, rgb: factory), on: transport)
        }
    }

    /// Puts back all colours the keyboard had before this tool first changed one.
    public func restorePalette() throws -> StateReply {
        try withDeviceForWriting { transport in
            _ = try Session.open(transport) // the wrong keyboard is reported before a missing file
            return try change(.restore(OriginalPalette.load(from: supportDirectory)), on: transport)
        }
    }

    // MARK: Helpers. All of these run while the lock is held.

    private static func effectWithOwnColours(_ effect: Int) throws -> Int {
        guard FirmwareEffects.withOwnColours.contains(effect) else {
            throw Hi75Error.outOfRange(field: Strings.effectWithColoursField, value: effect, allowed: FirmwareEffects.withOwnColours)
        }
        return effect
    }

    private func change(_ edit: PaletteEdit, on transport: Transport) throws -> StateReply {
        // Read first: a read that failed after a good write would look like a failed write.
        let config = try readConfigForDisplay(Session.open(transport))
        shownPalette = ShownPalette()
        let outcome = try PaletteWriter(
            transport: transport, supportDirectory: supportDirectory, now: now, sleep: sleep, criticalSection: criticalSection
        ).apply(edit)
        switch outcome {
        case .unchanged(let palette), .written(let palette, _, _):
            shownPalette = ShownPalette(bytes: palette.bytes, backupsChangedAt: Backup.lastChange(in: backupRoot))
        }
        return state(config)
    }

    /// Reads the palette from the keyboard if what is known of it may be out of date; `session` is
    /// asked for only then. A failure is no error: without a palette the rest of the state stands.
    func refreshShownPalette(_ session: () throws -> Session) {
        forgetShownPaletteIfOutdated()
        guard shownPalette.bytes == nil, shownPalette.attempts < ShownPalette.attemptLimit else { return }
        shownPalette.attempts += 1
        if let bytes = try? session().readPalette(), PaletteLayout.problem(in: bytes) == nil { shownPalette.bytes = bytes }
    }

    /// Whoever writes a palette, in this process or another, makes a backup first.
    func forgetShownPaletteIfOutdated() {
        let lastChange = Backup.lastChange(in: backupRoot)
        if shownPalette.backupsChangedAt != lastChange { shownPalette = ShownPalette(backupsChangedAt: lastChange) }
    }

    func state(_ config: ConfigBlock) -> StateReply {
        StateReply(config, calibration: calibrationStore.load(), palette: shownPalette.bytes)
    }
}

/// What was last read of the palette, so that a poll every 2 s does not read it again. Forgotten
/// when the keyboard goes away. A change made without this tool, for example by the vendor's
/// program on another computer, is seen once the keyboard has been away.
struct ShownPalette {
    static let attemptLimit = 3

    var bytes: [UInt8]?
    var backupsChangedAt: Date?
    /// Reads that were tried. Limited, so that a palette that cannot be read is not read forever.
    var attempts = 0
}
