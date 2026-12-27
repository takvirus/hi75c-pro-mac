import Foundation

/// The steps of the setup guide, in order. `setup.js` has the same list; its check.mjs compares them.
public enum SetupStep: String, Codable, CaseIterable, Sendable { case welcome, connect, calibrate, backup, bluetooth, ready }

/// How far the user is with the setup guide.
public struct SetupProgress: Codable, Equatable, Sendable {
    /// Where the guide is open, or was when the app quit.
    public var step: SetupStep?
    /// The guide was gone through to the end once. Putting it off does not count.
    public var isComplete: Bool

    public init(step: SetupStep? = nil, isComplete: Bool = false) {
        self.step = step
        self.isComplete = isComplete
    }

    /// Each value on its own, as in `Preferences`: what is damaged shows the guide again.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        step = try? values.decodeIfPresent(SetupStep.self, forKey: .step)
        isComplete = (try? values.decodeIfPresent(Bool.self, forKey: .isComplete)) ?? false
    }

    /// The step to open the guide at when the app starts; nil: no guide.
    public var stepAtLaunch: SetupStep? { step ?? (isComplete ? nil : .welcome) }
}

/// What the user switched on: in the Wireless section of the Keyboard tab, and in the Lab tab.
public struct Experiments: Codable, Equatable, Sendable {
    /// Whether the lighting may be written over the 2.4G receiver.
    public var receiverWrites: Bool
    /// Whether the two experiments that write over Bluetooth may be run.
    public var bluetoothWrites: Bool
    /// Whether the lighting may be written over Bluetooth.
    public var bluetoothLighting: Bool
    /// Whether the page shows the Lab tab. Allows nothing by itself: without it the two experiments
    /// are refused, and with it they still need `bluetoothWrites`.
    public var showLab: Bool

    public init(receiverWrites: Bool = false, bluetoothWrites: Bool = false, bluetoothLighting: Bool = false, showLab: Bool = false) {
        self.receiverWrites = receiverWrites
        self.bluetoothWrites = bluetoothWrites
        self.bluetoothLighting = bluetoothLighting
        self.showLab = showLab
    }

    /// Anything but a plain `true` is off.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        receiverWrites = (try? values.decodeIfPresent(Bool.self, forKey: .receiverWrites)) ?? false
        bluetoothWrites = (try? values.decodeIfPresent(Bool.self, forKey: .bluetoothWrites)) ?? false
        bluetoothLighting = (try? values.decodeIfPresent(Bool.self, forKey: .bluetoothLighting)) ?? false
        showLab = (try? values.decodeIfPresent(Bool.self, forKey: .showLab)) ?? false
    }
}

/// What the user chose for the app itself, as kept in `preferences.json` in the support folder.
///
/// To add one: a property, a line in `init(from:)`, and its key. Every value is optional and is read
/// on its own, so one that is missing or damaged says "not chosen" and takes nothing else with it.
public struct Preferences: Codable, Equatable, Sendable {
    /// Nil: follow the Mac.
    public var language: Language?

    /// Nil: the setup guide was never opened.
    public var setup: SetupProgress?

    /// Nil: all off.
    public var experiments: Experiments?

    public init(language: Language? = nil, setup: SetupProgress? = nil, experiments: Experiments? = nil) {
        self.language = language
        self.setup = setup
        self.experiments = experiments
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case language, setup, experiments }
    static let keys = CodingKeys.allCases.map(\.rawValue)

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        language = try? values.decodeIfPresent(Language.self, forKey: .language)
        setup = try? values.decodeIfPresent(SetupProgress.self, forKey: .setup)
        experiments = try? values.decodeIfPresent(Experiments.self, forKey: .experiments)
    }
}

/// Reads and changes the preferences. Never fails to read: a file that is missing or damaged is the
/// same as no choice.
public final class PreferencesStore: Sendable {
    public static let fileName = "preferences.json"

    private let url: URL
    private let lock = NSLock()

    public init(directory: URL) { url = directory.appendingPathComponent(Self.fileName) }

    public func load() -> Preferences {
        guard let data = try? Data(contentsOf: url) else { return Preferences() }
        return (try? JSONDecoder().decode(Preferences.self, from: data)) ?? Preferences()
    }

    /// Keys this version does not know, from a newer one, are kept.
    public func update(_ change: (inout Preferences) -> Void) throws {
        try lock.withLock {
            var preferences = load()
            change(&preferences)
            try Storage.perform {
                let known = try JSONSerialization.jsonObject(with: JSONEncoder().encode(preferences)) as? [String: Any] ?? [:]
                var object = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any] ?? [:]
                for key in Preferences.keys { object[key] = known[key] } // nil removes it
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
                    .write(to: url, options: .atomic)
            }
        }
    }
}
