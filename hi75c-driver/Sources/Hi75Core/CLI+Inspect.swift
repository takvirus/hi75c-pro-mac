import Foundation

extension CLI {
    func status() throws {
        let devices = try context.listDevices()
        let hasWired = devices.contains(.wired)
        say(Strings.wiredKeyboard(hasWired ? Strings.present : Strings.absent))
        say(Strings.receiver(devices.contains(.dongle) ? Strings.present : Strings.absent))
        say(Strings.deviceCount(devices.count))
        say(Strings.noBluetoothHere)
        if !hasWired { say(Strings.plugInCable) }
    }

    func probe(backup: Bool, backupRoot: String?) throws {
        let root = try backupRoot.map { try Backup.customRoot($0, home: context.homeDirectory) }
            ?? Backup.root(in: context.supportDirectory)

        // Read first and print later: a slow reader of the output must not hold the lock.
        let (modelID, config, paletteRead) = try context.keyboard.withDevice { transport in
            let session = try Session.open(transport)
            let config = try session.readConfigUnchecked()
            return (session.modelID, config, Result { try session.readPalette() })
        }
        say(Strings.modelLine(Hex.byte(modelID)))
        say(Strings.configHeading(ConfigBlock.size))
        Hex.dump(config.bytes).forEach(context.out)
        say(config.hasValidTrailer ? Strings.trailerCorrect : Strings.trailerWrong(Hex.string(config.tail)))
        context.out("")
        Annotator.fields(of: config).forEach(say)

        let palette = try paletteRead.get()
        say(Strings.firstColoursHeading)
        for i in 0..<7 { context.out("  \(i + 1): \(Hex.string(palette[(i * 3)..<(i * 3 + 3)]))") }

        // A block with a bad trailer must not end up in a backup someone might trust later.
        guard config.hasValidTrailer else { throw Hi75Error.badTrailer(config.tail) }
        guard backup else { return }
        let folder = try Backup.write(
            modelID: modelID, config: config, palette: palette, label: BackupLabel(reason: .manual),
            root: root, date: context.now())
        say(Strings.backupSaved(folder.path))
    }
}
