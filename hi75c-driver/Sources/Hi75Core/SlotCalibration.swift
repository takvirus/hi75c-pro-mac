import Foundation

/// The config dumps a calibration is concluded from, as compact hex.
public struct CalibrationEvidence: Codable, Equatable, Sendable {
    /// Around one press of "brighter" or "dimmer".
    public let before: String
    public let after: String
    /// Taken when the user said the light was at its brightest.
    public let maxSnapshot: String
    /// Around one press of "faster". Both or neither.
    public let speedBefore: String?
    public let speedAfter: String?

    public init(
        before: String, after: String, maxSnapshot: String, speedBefore: String? = nil, speedAfter: String? = nil
    ) {
        self.before = before
        self.after = after
        self.maxSnapshot = maxSnapshot
        self.speedBefore = speedBefore
        self.speedAfter = speedAfter
    }
}

/// What was measured on this very keyboard. Lighting cannot be edited without it.
///
/// SAFETY: a wrong slot base makes every later write land in another effect's slot, and the
/// read-back would still match. So the values are always derived from evidence, on creation
/// and again on load; there is deliberately no way to state them.
public struct Calibration: Equatable, Sendable {
    public static let brightnessLimits = 1...9

    public let slotBase: SlotHypothesis
    public let brightnessMax: Int
    public let speedFasterIsHigher: Bool?
    public let measuredAt: String
    public let modelID: String
    public let evidence: CalibrationEvidence

    public init(evidence: CalibrationEvidence, measuredAt: String) throws {
        let before = try ValidatedConfig(hex: evidence.before, name: "before")
        let after = try ValidatedConfig(hex: evidence.after, name: "after")
        let brightest = try ValidatedConfig(hex: evidence.maxSnapshot, name: "maxSnapshot")

        let base: SlotHypothesis
        let change: ByteChange
        switch CalibrationAnalyzer.analyze(before: before, after: after) {
        case .brightness(let found, let step): (base, change) = (found, step)
        case .inconclusive(let reason, _): throw Hi75Error.calibrationInconclusive(reason)
        case .speed: throw Hi75Error.calibrationInconclusive(Strings.notBrightness)
        }

        guard brightest.effectID == before.effectID else {
            throw Hi75Error.calibrationInconclusive(
                Strings.effectChangedBetweenSteps(from: before.effectID, to: brightest.effectID))
        }
        let maximum = Int(brightest[change.offset])
        let seen = Int(max(change.before, change.after))
        guard Self.brightnessLimits.contains(maximum) else {
            throw Hi75Error.calibrationInconclusive(
                Strings.maximumOutOfRange(
                    maximum, from: Self.brightnessLimits.lowerBound, to: Self.brightnessLimits.upperBound))
        }
        guard maximum >= seen else {
            throw Hi75Error.calibrationInconclusive(Strings.maximumBelowSeen(maximum, seen: seen))
        }

        slotBase = base
        brightnessMax = maximum
        speedFasterIsHigher = try Self.speedDirection(evidence, base: base)
        self.measuredAt = measuredAt
        self.evidence = evidence
        modelID = Hex.byte(Session.supportedModel)
    }

    private static func speedDirection(_ evidence: CalibrationEvidence, base: SlotHypothesis) throws -> Bool? {
        if evidence.speedBefore == nil, evidence.speedAfter == nil { return nil }
        guard let speedBefore = evidence.speedBefore, let speedAfter = evidence.speedAfter else {
            throw Hi75Error.invalidParams(Strings.speedPairNeeded)
        }
        let analysis = CalibrationAnalyzer.analyzeSpeed(
            before: try ValidatedConfig(hex: speedBefore, name: "speedBefore"),
            after: try ValidatedConfig(hex: speedAfter, name: "speedAfter"))
        switch analysis {
        case .speed(base, let faster, _): return faster
        case .inconclusive(let reason, _): throw Hi75Error.calibrationInconclusive(Strings.speedStep(reason))
        case .speed, .brightness:
            throw Hi75Error.calibrationInconclusive(Strings.speedStepPointsElsewhere)
        }
    }
}

extension ValidatedConfig {
    /// `name` is the parameter to blame in the error.
    init(hex: String, name: String) throws {
        guard let bytes = Hex.parse(hex), let block = ConfigBlock(bytes) else {
            throw Hi75Error.invalidParams(Strings.needsHexDigits(name, ConfigBlock.size * 2))
        }
        guard let valid = ValidatedConfig(block) else { throw Hi75Error.badTrailer(block.tail) }
        self = valid
    }
}

extension Calibration: Codable {
    private enum CodingKeys: String, CodingKey {
        case slotBase, brightnessMax, speedFasterIsHigher, measuredAt, modelID, evidence
    }

    /// Concludes again from the stored evidence. The stored values must agree with it, so neither
    /// a hand-edited file nor one from before evidence was kept is accepted.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            evidence: values.decode(CalibrationEvidence.self, forKey: .evidence),
            measuredAt: values.decode(String.self, forKey: .measuredAt))
        guard try values.decode(Int.self, forKey: .slotBase) == slotBase.rawValue,
            try values.decode(Int.self, forKey: .brightnessMax) == brightnessMax,
            try values.decodeIfPresent(Bool.self, forKey: .speedFasterIsHigher) == speedFasterIsHigher,
            try values.decode(String.self, forKey: .modelID) == modelID
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .evidence, in: values, debugDescription: "stored values do not follow from the evidence")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(slotBase.rawValue, forKey: .slotBase)
        try values.encode(brightnessMax, forKey: .brightnessMax)
        try values.encodeIfPresent(speedFasterIsHigher, forKey: .speedFasterIsHigher)
        try values.encode(measuredAt, forKey: .measuredAt)
        try values.encode(modelID, forKey: .modelID)
        try values.encode(evidence, forKey: .evidence)
    }
}

struct CalibrationStore {
    let url: URL

    /// A missing, damaged or inconsistent file all mean the same thing: not calibrated.
    func load() -> Calibration? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Calibration.self, from: data)
    }

    func save(_ calibration: Calibration) throws {
        try Storage.perform {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Storage.writeJSON(calibration, to: url, options: .atomic)
        }
    }
}
