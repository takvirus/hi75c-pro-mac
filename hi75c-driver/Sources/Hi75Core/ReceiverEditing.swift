import Foundation

/// What Hi75Core lends to the writer for the 2.4G receiver, which is in Hi75AppSupport with everything
/// else that is wireless: the lighting edit, its guard, and a look at the backups.
///
/// SAFETY: bytes in, bytes out, and nothing is sent from here. No block of a backup comes out: the
/// config over the cable and the one over the receiver differ in bytes nobody has explained, and a
/// block of the one link written over the other is how a keyboard of this family was broken
/// (research/wireless-write-study.md, sections 10 and 12). `SafetyTests` pins what is public here.
public struct ReceiverEditing: Sendable {
    /// As the page sends it, with the keys of `setLighting`. What is nil stays.
    public struct Lighting: Decodable, Equatable, Sendable {
        public static let keys = LightingParameters.keys
        public let effectId: Int?
        public let brightness: Int?
        public let speed: Int?
        public let color: Int?

        public init(effectId: Int? = nil, brightness: Int? = nil, speed: Int? = nil, color: Int? = nil) {
            self.effectId = effectId
            self.brightness = brightness
            self.speed = speed
            self.color = color
        }
    }

    /// Two bytes that say something about the link and the firmware. Never changed over the air,
    /// whatever an edit allows.
    public static let linkFlag = 14
    static let firmwareTag = 25

    /// The effects that Fn + \ goes through, but for the one that holds a flag in another byte.
    public static let ordinaryEffects = FirmwareEffects.fnCycle.filter { $0 != FirmwareEffects.customFlagEffect }

    public static var toolVersion: String { ToolInfo.version }

    private let supportDirectory: URL
    /// Replaced only by tests, to prove that the guard stops a buggy edit.
    var compute: @Sendable (ConfigEdit, ValidatedConfig, Calibration?) throws -> ValidatedConfig = {
        try $0.result(from: $1, calibration: $2)
    }

    public init(supportDirectory: URL) { self.supportDirectory = supportDirectory }

    /// Ctrl-C, `kill` and logging out wait until `work` is over, as with a write over the cable.
    public static func uninterrupted<T>(_ work: () throws -> T) throws -> T { try CriticalSection.deferringSignals(work) }

    // MARK: The way back

    /// Whether the cable could put things right: the original backup is there and undamaged, and so is
    /// one the user had. Changes nothing.
    public func canBeUndoneOverTheCable() -> Bool {
        let root = Backup.root(in: supportDirectory)
        let entries = Backup.list(root: root)
        guard case .saved = OriginalBackup.state(among: entries, in: supportDirectory) else { return false }
        return entries.contains { !$0.meta.isOfSelfTest && Backup.isSound($0, root: root) }
    }

    /// Where `block` differs from the newest sound backup, for the user to see. The backup itself stays
    /// in here.
    public func differencesFromNewestBackup(_ block: [UInt8]) -> (id: String, changes: [ByteChange])? {
        let root = Backup.root(in: supportDirectory)
        guard let block = ConfigBlock(block),
            let entry = Backup.list(root: root).first(where: { !$0.meta.isOfSelfTest && Backup.isSound($0, root: root) })
        else { return nil }
        return (entry.id, entry.config.changes(to: block))
    }

    // MARK: Edits

    public func lighting(_ change: Lighting, on block: [UInt8]) throws -> [UInt8] {
        try result(
            of: .lighting(effect: change.effectId, brightness: change.brightness, speed: change.speed, color: change.color),
            on: validated(block))
    }

    /// Effect 1, or 2 when it is 1 already.
    public func otherEffect(on block: [UInt8]) throws -> [UInt8] {
        let current = try validated(block)
        return try result(of: .lighting(effect: current.effectID == 1 ? 2 : 1), on: current)
    }

    /// One brightness changed inside `range`: that of the current effect if it lies there, else that of
    /// the first effect that has its own there, whose number is then not set. The new value is the
    /// highest there is, or one less.
    public func otherBrightness(on block: [UInt8], within range: Range<Int>) throws -> [UInt8] {
        let current = try validated(block)
        guard let calibration = calibration() else { throw Hi75Error.notCalibrated }
        func slot(_ effect: Int) -> Int? {
            guard FirmwareEffects.adjustable.contains(effect), let slot = calibration.slotBase.slotOffset(effect: UInt8(effect)) else { return nil }
            return range.contains(slot) ? slot : nil
        }
        let effects = [Int(current.effectID)] + FirmwareEffects.adjustable.sorted()
        guard let effect = effects.first(where: { slot($0) != nil }), let slot = slot(effect) else {
            throw Hi75Error.effectNotAdjustable(Int(current.effectID))
        }
        let most = calibration.brightnessMax
        let edited = try compute(.lighting(effect: effect, brightness: Int(current[slot]) == most ? most - 1 : most), current, calibration)
        var bytes = current.bytes
        bytes.replaceSubrange(range, with: edited.bytes[range])
        guard let target = ValidatedConfig(bytes) else { throw Hi75Error.editOutOfBounds([ConfigBlock.trailerOffset]) }
        try Self.check(from: current, to: target, allowed: [slot])
        return target.bytes
    }

    private func calibration() -> Calibration? {
        CalibrationStore(url: supportDirectory.appendingPathComponent("calibration.json")).load()
    }

    private func validated(_ block: [UInt8]) throws -> ValidatedConfig {
        guard let config = ValidatedConfig(block) else { throw Hi75Error.badTrailer(Array(block.suffix(2))) }
        return config
    }

    private func result(of edit: ConfigEdit, on current: ValidatedConfig) throws -> [UInt8] {
        let calibration = calibration()
        let target = try compute(edit, current, calibration)
        try Self.check(from: current, to: target, allowed: edit.allowedOffsets(current: current, calibration: calibration))
        return target.bytes
    }

    private static func check(from current: ValidatedConfig, to target: ValidatedConfig, allowed: Set<Int>) throws {
        try DiffGuard.check(from: current, to: target, allowed: allowed.subtracting([linkFlag, firmwareTag]))
    }
}
