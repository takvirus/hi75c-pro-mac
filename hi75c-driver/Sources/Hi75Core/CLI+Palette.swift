import Foundation

/// The palette commands. Besides these, only `Controller+Palette` reaches `PaletteWriter`.
extension CLI {
    func palette() throws {
        let bytes = try context.keyboard.withDevice { try Session.open($0).readPalette() }
        say(Strings.paletteHeading)
        say(Strings.paletteRows)
        for row in 0..<PaletteLayout.rowCount {
            let cells = bytes[PaletteLayout.rowOffsets(row)]
            let isEffect = FirmwareEffects.adjustable.contains(row)
            context.out(
                String(format: "%2d", row) + "  " + Self.colours(cells)
                    + (Array(cells) == PaletteLayout.factoryRow ? "" : Strings.notFactoryColours[context.language])
                    + (isEffect ? "" : Strings.notAnEffectWithColours[context.language]))
        }
        say(Strings.paletteTail(Hex.string(bytes[PaletteLayout.colourOffsets.upperBound...])))
        if let problem = PaletteLayout.problem(in: bytes) { throw Hi75Error.paletteInvalid(problem) }
    }

    func paletteSet(effect: Int, slot: Int, rgb: [UInt8]) throws {
        try applyPalette(.setColour(effect: effect, slot: slot, rgb: rgb))
        say(Strings.howToUseSlot(
            effect: effect, slot: slot, command: "hi75ctl set --effect \(effect) --color \(slot)"))
    }

    func paletteRestore(id: String) throws {
        let saved = try id == OriginalPalette.id
            ? OriginalPalette.load(from: context.supportDirectory)
            : Backup.loadPalette(id: id, root: Backup.root(in: context.supportDirectory))
        try applyPalette(.restore(saved))
    }

    private func applyPalette(_ edit: PaletteEdit) throws {
        // Printed after the lock is given back.
        let outcome = try context.keyboard.withDevice { transport in
            try backupKeeper.cleaningUp {
                try PaletteWriter(
                    transport: transport, supportDirectory: context.supportDirectory, now: context.now,
                    sleep: context.sleep, criticalSection: context.criticalSection
                ).apply(edit)
            }
        }
        switch outcome {
        case .unchanged: say(Strings.paletteUnchanged)
        case .written(_, let changes, let backupID):
            say(Strings.paletteWritten(changes.count))
            for change in changes {
                context.out("pal[\(change.offset)] \(Hex.byte(change.before)) → \(Hex.byte(change.after))")
            }
            say(Strings.howToUndoPalette(backupID))
        }
    }

    private static func colours(_ cells: ArraySlice<UInt8>) -> String {
        stride(from: cells.startIndex, to: cells.endIndex, by: PaletteLayout.colourSize).map { start in
            cells[start..<start + PaletteLayout.colourSize].map { String(format: "%02X", $0) }.joined()
        }.joined(separator: " ")
    }
}
