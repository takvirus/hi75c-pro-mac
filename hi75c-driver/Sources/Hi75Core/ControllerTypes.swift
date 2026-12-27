/// The JSON shapes of the GUI contract. Every key is always present; "no value" is `null`.
/// Text for the user is `{ "vi": …, "en": … }`, so that the page can change its language on the spot.

/// Encodes nil as an explicit `null`, where a plain optional would drop the key.
@propertyWrapper
public struct Nullable<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var wrappedValue: Value?

    public init(wrappedValue: Value?) { self.wrappedValue = wrappedValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        wrappedValue = container.decodeNil() ? nil : try container.decode(Value.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let wrappedValue { try container.encode(wrappedValue) } else { try container.encodeNil() }
    }
}

public struct StatusReply: Codable, Equatable, Sendable {
    public enum Connection: String, Codable, Sendable { case wired, none }

    public let connection: Connection
    public let dongle: Bool
    /// `A3` for the supported keyboard. Nil when not wired or when it could not be read.
    @Nullable public var model: String?
    /// The raw byte, 0...255; see `OSMode`. Nil when not wired, when it is another model, or when
    /// the config could not be read whole.
    @Nullable public var osMode: Int?
    @Nullable public var calibration: CalibrationReply?
    public let backups: Int
    /// Whether `restorePalette` has something to put back.
    public let originalPalette: OriginalPaletteState
    public let version: String
}

public struct CalibrationReply: Codable, Equatable, Sendable {
    public let slotBase: Int
    public let brightnessMax: Int
    @Nullable public var speedFasterIsHigher: Bool?
    public let measuredAt: String

    init(_ calibration: Calibration) {
        slotBase = calibration.slotBase.rawValue
        brightnessMax = calibration.brightnessMax
        _speedFasterIsHigher = Nullable(wrappedValue: calibration.speedFasterIsHigher)
        measuredAt = calibration.measuredAt
    }
}

public struct StateReply: Codable, Equatable, Sendable {
    public struct Slot: Codable, Equatable, Sendable {
        public let effect: Int
        public let brightness: Int
        public let speed: Int
        public let color: Int
    }

    /// The raw bytes, whatever they hold; see `ConfigField`.
    public struct Settings: Codable, Equatable, Sendable {
        public let sleepTimer: Int
        public let knobMode: Int
        public let debounce: Int
    }

    /// The seven colours of an effect. Its `Slot.color` is the index of the one in use.
    public struct EffectColours: Codable, Equatable, Sendable {
        public struct Colour: Codable, Equatable, Sendable {
            /// `rrggbb`, lowercase.
            public let rgb: String
            public let isFactory: Bool
        }

        public let effect: Int
        public let colours: [Colour]
    }

    public let effectId: Int
    public let rawHex: String
    public let trailerOK: Bool
    /// Nil when the block cannot be trusted. Needs no calibration.
    @Nullable public var settings: Settings?
    /// Nil until calibrated, or when the block cannot be trusted.
    @Nullable public var slots: [Slot]?
    /// One entry for each of `FirmwareEffects.withOwnColours`. Nil when the palette could not
    /// be read, or has not been read since it may have changed.
    @Nullable public var palette: [EffectColours]?

    init(_ config: ConfigBlock, calibration: Calibration?, palette: [UInt8]?) {
        effectId = Int(config.effectID)
        rawHex = Hex.compact(config.bytes)
        trailerOK = config.hasValidTrailer
        _settings = Nullable(wrappedValue: config.hasValidTrailer
            ? Settings(
                sleepTimer: Int(config[ConfigField.sleepTimer]), knobMode: Int(config[ConfigField.knobMode]),
                debounce: Int(config[ConfigField.debounce]))
            : nil)
        var slots: [Slot]?
        if let calibration, config.hasValidTrailer {
            slots = ConfigEdit.effects.compactMap { effect in
                calibration.slotBase.slotOffset(effect: UInt8(effect)).map {
                    Slot(
                        effect: effect, brightness: Int(config[$0]),
                        speed: Int(config[$0 + 1] >> 4), color: Int(config[$0 + 1] & 0x0F))
                }
            }
        }
        _slots = Nullable(wrappedValue: slots)
        _palette = Nullable(wrappedValue: palette.map { bytes in
            FirmwareEffects.withOwnColours.map { effect in
                EffectColours(effect: effect, colours: PaletteLayout.slots.map { slot in
                    let colour = bytes[PaletteLayout.slotOffsets(effect: effect, slot: slot)]
                    let factory = PaletteLayout.factoryRow[PaletteLayout.slotOffsets(effect: 0, slot: slot)]
                    return .init(rgb: Hex.compact(colour), isFactory: colour.elementsEqual(factory))
                })
            }
        })
    }
}

public struct SnapshotReply: Codable, Equatable, Sendable {
    public let rawHex: String
}

public struct AnalysisReply: Codable, Equatable, Sendable {
    public let ok: Bool
    @Nullable public var slotBase: Int?
    /// The byte that changed and its raw values; set whenever exactly one byte changed.
    @Nullable public var offset: Int?
    @Nullable public var from: Int?
    @Nullable public var to: Int?
    public let effectId: Int
    @Nullable public var speedFasterIsHigher: Bool?
    public let message: LocalizedText
}

public struct BackupListReply: Codable, Equatable, Sendable {
    /// Newest first.
    public let backups: [BackupReply]
    public let original: OriginalBackupReply
    /// How many of the backups made before a write are kept.
    public let automaticLimit: Int

    init(_ entries: [Backup.Entry], original: OriginalBackup.State) {
        backups = entries.map(BackupReply.init)
        self.original = OriginalBackupReply(original)
        automaticLimit = BackupRule.automaticLimit
    }
}

/// The first backup, which is never deleted. `id` and `createdAt` are nil when there is none, and when
/// the note of which one it is cannot be read.
public struct OriginalBackupReply: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable { case none, saved, missing, damaged }

    public let state: State
    @Nullable public var id: String?
    @Nullable public var createdAt: String?

    init(_ original: OriginalBackup.State) {
        let note: OriginalBackup.Note?
        switch original {
        case .none: (state, note) = (.none, nil)
        case .saved(let it): (state, note) = (.saved, it)
        case .missing(let it): (state, note) = (.missing, it)
        case .damaged(let it): (state, note) = (.damaged, it)
        }
        id = note?.id
        createdAt = note?.createdAt
    }
}

public struct BackupReply: Codable, Equatable, Sendable {
    public let id: String
    public let createdAt: String
    public let reason: LocalizedText
    public let effectId: Int
    /// The block is one the self-test wrote: nothing to go back to.
    public let selfTestState: Bool
    /// Made by a person, and so never deleted.
    public let isManual: Bool

    init(_ entry: Backup.Entry) {
        id = entry.id
        createdAt = entry.meta.timestamp
        reason = entry.meta.reasonText
        effectId = Int(entry.config.effectID)
        selfTestState = entry.meta.selfTestState ?? false
        isManual = entry.meta.isMadeByHand
    }
}

// MARK: - Parameters

/// Parameters that can say which keys they take, so a misspelled key is an error instead of
/// being ignored.
protocol Parameters: Decodable {
    static var keys: Set<String> { get }
}

struct NoParameters: Parameters {
    static let keys: Set<String> = []
}

struct AnalyzeParameters: Parameters {
    enum Kind: String, Decodable { case brightness, speed }
    static let keys: Set<String> = ["before", "after", "kind"]
    let before: String
    let after: String
    let kind: Kind
}

/// `calibrationSave` takes the measurements only; it draws the conclusion itself.
extension CalibrationEvidence: Parameters {
    static let keys: Set<String> = ["before", "after", "maxSnapshot", "speedBefore", "speedAfter"]
}

struct LightingParameters: Parameters {
    static let keys: Set<String> = ["effectId", "brightness", "speed", "color"]
    let effectId: Int?
    let brightness: Int?
    let speed: Int?
    let color: Int?
}

/// For the calls that set one byte.
struct ValueParameters: Parameters {
    static let keys: Set<String> = ["value"]
    let value: Int
}

struct PaletteColourParameters: Parameters {
    static let keys: Set<String> = ["effectId", "slot", "rgb"]
    let effectId: Int
    let slot: Int
    let rgb: String
}

struct PaletteSlotParameters: Parameters {
    static let keys: Set<String> = ["effectId", "slot"]
    let effectId: Int
    let slot: Int
}

struct RestoreParameters: Parameters {
    static let keys: Set<String> = ["id"]
    let id: String
}
