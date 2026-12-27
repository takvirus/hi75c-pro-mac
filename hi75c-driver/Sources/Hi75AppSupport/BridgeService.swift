import Foundation
import Hi75Core

/// The frame a message came from, as reported by WebKit (never by the page).
public struct BridgeSender: Equatable, Sendable {
    public let isMainFrame: Bool
    public let scheme: String
    public let host: String
    public let port: Int

    public init(isMainFrame: Bool, scheme: String, host: String, port: Int) {
        self.isMainFrame = isMainFrame
        self.scheme = scheme
        self.host = host
        self.port = port
    }

    var isTrusted: Bool {
        isMainFrame && scheme == AppOrigin.scheme && host == AppOrigin.host && port == 0
    }
}

/// What the page gets when a call fails: `bridge.js` parses this from the rejection's message.
/// The message goes out in every language, so that it can follow a later switch.
public struct BridgeFailure: Error, Codable, Equatable, Sendable {
    public let code: String
    public let message: LocalizedText

    init(code: String, message: LocalizedText) {
        self.code = code
        self.message = message
    }

    init(_ error: Error) {
        if let failure = error as? BridgeFailure { self = failure; return }
        if let refusal = error as? ReceiverRefusal { self = refusal.failure; return }
        if let refusal = error as? BluetoothRefusal { self = refusal.failure; return }
        if let refusal = error as? BluetoothLightingRefusal { self = refusal.failure; return }
        self.init(code: (error as? Hi75Error)?.code ?? "unknown", message: LocalizedText(describing: error))
    }

    static let untrustedSender = BridgeFailure(code: "untrusted_sender", message: AppStrings.untrustedSender)
    static let readOnly = BridgeFailure(code: "read_only", message: AppStrings.readOnly)
    static let noReader = BridgeFailure(code: "no_wireless_reader", message: AppStrings.noReader)
    static let closing = BridgeFailure(code: "closing", message: AppStrings.closing)

    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(self)) ?? Data(), as: UTF8.self)
    }
}

/// `{ method, params }` as sent by `bridge.js`.
struct BridgeRequest: Equatable {
    let method: String
    let paramsJSON: Data
    let keys: Set<String>
    var hasNoParams: Bool { keys.isEmpty }

    init(messageBody: Any) throws {
        guard let body = messageBody as? [String: Any], Set(body.keys).isSubset(of: ["method", "params"]) else {
            throw Hi75Error.invalidParams(AppStrings.needsMethodAndParams)
        }
        guard let method = body["method"] as? String else { throw Hi75Error.invalidParams(AppStrings.missingMethod) }
        // The validity check matters: serializing anything else raises an Objective-C exception.
        guard let params = (body["params"] ?? [:]) as? [String: Any], JSONSerialization.isValidJSONObject(params) else {
            throw Hi75Error.invalidParams(AppStrings.paramsNotObject)
        }
        self.method = method
        keys = Set(params.keys)
        paramsJSON = try JSONSerialization.data(withJSONObject: params)
    }
}

/// What the page can ask of the app itself: the wireless keyboard, which `Controller` knows nothing
/// about, the language and the setup guide. The web UI's check.mjs reads these cases.
enum AppMethod: String, CaseIterable {
    case wirelessState, labState
    /// Shows the Lab tab, or hides it. Sends nothing, and switches none of the writes on.
    case labSetShown
    /// Allows writing over the 2.4G receiver, or forbids it. Sends nothing.
    case labSetWrites
    /// These two write to the keyboard, over the receiver and nothing else, and only when that is allowed.
    case labRun, receiverLighting
    /// Many reads over Bluetooth, and an end to them. Neither writes anything to the keyboard.
    case labCensusStart, labCensusStop
    /// Allows the two experiments over Bluetooth, or forbids them. Sends nothing.
    case labSetBluetoothWrites
    /// Runs one of the two. It and `bluetoothLighting` write over Bluetooth, and nothing else does.
    case labBluetoothRun
    /// Allows the lighting over Bluetooth, or forbids it; and lets it go on after a read that nothing
    /// explains. Neither sends anything.
    case labSetBluetoothLighting, bluetoothLightingReview
    /// Changes the lighting over Bluetooth, when that is allowed.
    case bluetoothLighting
    /// These three do something, and are the user's to start.
    case wirelessRefresh, wirelessAskForAccess, wirelessOpenSettings
    /// Saves the language the user chose on the page. Touches nothing of the keyboard.
    case setLanguage
    /// Remembers where the user is in the setup guide. Touches nothing of the keyboard either.
    case saveSetup
    /// Quits the app and opens it again: macOS may give a new permission only to a new process.
    case reopenApp
}

/// The page's only way to the keyboard: checks who is asking and what for, then runs
/// `Controller.handle` on one serial queue, away from the main thread.
public final class BridgeService: Sendable {
    public typealias Reply = Result<String, BridgeFailure>

    public enum Access: Sendable {
        case full
        /// For unattended checks. A list of what is allowed, so a new method starts out refused.
        case readOnly

        func permits(_ method: String) -> Bool {
            switch self {
            case .full: return true
            case .readOnly: return ["status", "readState", "listBackups", "wirelessState", "labState", "setLanguage"].contains(method)
            }
        }
    }

    private let controller: Controller
    private let access: Access
    private let wireless: WirelessMonitor?
    private let language: LanguageSetting
    private let setup: SetupSetting
    private let openSettings: @Sendable () -> Void
    private let reopen: @Sendable () -> Void
    private let queue = DispatchQueue(label: "local.hi75c.pro.keyboard", qos: .userInitiated)
    /// Touched only on `queue`.
    nonisolated(unsafe) private var isClosed = false

    /// `openSettings` shows the page of System Settings where the permission is given. `reopen` quits
    /// the app and opens it again.
    public init(
        controller: Controller, access: Access, wireless: WirelessMonitor?, language: LanguageSetting,
        setup: SetupSetting, openSettings: @escaping @Sendable () -> Void, reopen: @escaping @Sendable () -> Void
    ) {
        self.controller = controller
        self.access = access
        self.wireless = wireless
        self.language = language
        self.setup = setup
        self.openSettings = openSettings
        self.reopen = reopen
    }

    /// `completion` is called exactly once: right away for a refusal, otherwise on a queue.
    public func submit(_ messageBody: Any, from sender: BridgeSender, completion: @escaping @Sendable (Reply) -> Void) {
        guard sender.isTrusted else { return completion(.failure(.untrustedSender)) }
        let request: BridgeRequest
        do { request = try BridgeRequest(messageBody: messageBody) } catch {
            return completion(.failure(BridgeFailure(error)))
        }
        guard access.permits(request.method) else { return completion(.failure(.readOnly)) }
        // Not on the queue: these need not wait for the cable, nor hold it up.
        if let method = AppMethod(rawValue: request.method) {
            if method == .labRun || method == .receiverLighting { return write(method, request, completion: completion) }
            if method == .labBluetoothRun { return runOverBluetooth(request, completion: completion) }
            if method == .bluetoothLighting { return lightOverBluetooth(request, completion: completion) }
            return completion(run(method, request))
        }
        queue.async { completion(self.run(request)) }
    }

    /// Lets the calls already accepted finish, refuses later ones, then calls `completion`.
    /// Quitting must go through here: a write that is cut short is never verified.
    public func close(completion: @escaping @Sendable () -> Void) {
        wireless?.stop()
        queue.async {
            self.isClosed = true
            guard let wireless = self.wireless else { return completion() }
            wireless.whenNothingIsWritten(completion)
        }
    }

    /// The writes over the receiver, which take a few seconds, on the queue of `WirelessMonitor`.
    private func write(_ method: AppMethod, _ request: BridgeRequest, completion: @escaping @Sendable (Reply) -> Void) {
        let job: ReceiverJob
        do { job = try Self.job(method, request) } catch { return completion(.failure(BridgeFailure(error))) }
        guard let wireless else { return completion(.failure(.noReader)) }
        wireless.perform(job) { error in
            if let error { return completion(.failure(BridgeFailure(error))) }
            completion(method == .labRun ? Self.success(wireless.labState()) : Self.success(wireless.snapshot()))
        }
    }

    private struct ExperimentChoice: Decodable {
        let experiment: LabExperiment
        let isRestarted: Bool?
    }

    private static func job(_ method: AppMethod, _ request: BridgeRequest) throws -> ReceiverJob {
        if method == .labRun {
            guard request.keys.isSubset(of: ["experiment", "isRestarted"]),
                let choice = try? JSONDecoder().decode(ExperimentChoice.self, from: request.paramsJSON)
            else {
                throw Hi75Error.invalidParams(AppStrings.needsExperiment)
            }
            return .experiment(choice.experiment, isRestarted: choice.isRestarted ?? false)
        }
        return .lighting(try lighting(request))
    }

    private static func lighting(_ request: BridgeRequest) throws -> ReceiverEditing.Lighting {
        guard request.keys.isSubset(of: ReceiverEditing.Lighting.keys), !request.keys.isEmpty,
            let change = try? JSONDecoder().decode(ReceiverEditing.Lighting.self, from: request.paramsJSON)
        else { throw Hi75Error.invalidParams(AppStrings.needsLighting) }
        return change
    }

    private func lightOverBluetooth(_ request: BridgeRequest, completion: @escaping @Sendable (Reply) -> Void) {
        let change: ReceiverEditing.Lighting
        do { change = try Self.lighting(request) } catch { return completion(.failure(BridgeFailure(error))) }
        guard let wireless else { return completion(.failure(.noReader)) }
        wireless.lightOverBluetooth(change) { error in
            let isUnchanged = error is BluetoothLightingUnchanged
            if let error, !isUnchanged { return completion(.failure(BridgeFailure(error))) }
            completion(Self.success(BluetoothLightingAnswer(isUnchanged: isUnchanged, wireless: wireless.snapshot())))
        }
    }

    private struct BluetoothChoice: Decodable {
        let experiment: BluetoothExperiment
        let block: String
    }

    /// `block`: what the page showed the user as the block to be sent, two digits a byte. It is compared
    /// with what would go out, and never sent.
    private func runOverBluetooth(_ request: BridgeRequest, completion: @escaping @Sendable (Reply) -> Void) {
        guard request.keys == ["experiment", "block"], let choice = try? JSONDecoder().decode(BluetoothChoice.self, from: request.paramsJSON) else {
            return completion(.failure(BridgeFailure(Hi75Error.invalidParams(AppStrings.needsBluetoothExperiment))))
        }
        guard let wireless else { return completion(.failure(.noReader)) }
        wireless.runOverBluetooth(choice.experiment, shown: choice.block) { error in
            completion(error.map { .failure(BridgeFailure($0)) } ?? Self.success(wireless.labState()))
        }
    }

    private struct WritesChoice: Decodable { let isOn: Bool }

    private func setWrites(_ method: AppMethod, _ request: BridgeRequest) -> Reply {
        guard request.keys == ["isOn"], let choice = try? JSONDecoder().decode(WritesChoice.self, from: request.paramsJSON) else {
            return .failure(BridgeFailure(Hi75Error.invalidParams(AppStrings.needsSwitch)))
        }
        guard let wireless else { return .failure(.noReader) }
        do {
            switch method {
            case .labSetShown: try wireless.setShowsLab(choice.isOn)
            case .labSetBluetoothWrites: try wireless.setBluetoothWrites(choice.isOn)
            case .labSetBluetoothLighting: try wireless.setBluetoothLighting(choice.isOn)
            default: try wireless.setReceiverWrites(choice.isOn)
            }
        } catch { return .failure(BridgeFailure(error)) }
        return Self.success(wireless.labState())
    }

    private func run(_ method: AppMethod, _ request: BridgeRequest) -> Reply {
        if method == .setLanguage { return setLanguage(request) }
        if method == .saveSetup { return saveSetup(request) }
        if [.labSetShown, .labSetWrites, .labSetBluetoothWrites, .labSetBluetoothLighting].contains(method) { return setWrites(method, request) }
        guard request.hasNoParams else { return .failure(BridgeFailure(Hi75Error.invalidParams(AppStrings.takesNoKeys(method.rawValue)))) }
        if method == .reopenApp {
            reopen()
            return Self.success([String: String]())
        }
        guard let wireless else {
            if method == .labState { return Self.success(LabStateReply.off) }
            return method == .wirelessState ? Self.success(WirelessStateReply.off) : .failure(.noReader)
        }
        switch method {
        case .labState: return Self.success(wireless.labState())
        case .wirelessState, .setLanguage, .saveSetup, .reopenApp, .labSetWrites, .labRun, .receiverLighting, .labSetBluetoothWrites, .labBluetoothRun, .labSetBluetoothLighting,
            .bluetoothLighting, .labSetShown: break
        case .bluetoothLightingReview:
            do { try wireless.reviewBluetoothLighting() } catch { return .failure(BridgeFailure(error)) }
        case .labCensusStart, .labCensusStop:
            do {
                if method == .labCensusStart { try wireless.startCensus() } else { wireless.stopCensus() }
            } catch { return .failure(BridgeFailure(error)) }
            return Self.success(wireless.labState())
        case .wirelessRefresh: wireless.refresh()
        case .wirelessAskForAccess: wireless.askForAccess()
        case .wirelessOpenSettings: openSettings()
        }
        return Self.success(wireless.snapshot())
    }

    private struct LanguageChoice: Codable { let language: Language }

    private func setLanguage(_ request: BridgeRequest) -> Reply {
        guard request.keys == ["language"], let choice = try? JSONDecoder().decode(LanguageChoice.self, from: request.paramsJSON) else {
            return .failure(BridgeFailure(Hi75Error.invalidParams(AppStrings.needsLanguage)))
        }
        do { try language.choose(choice.language) } catch { return .failure(BridgeFailure(error)) }
        return Self.success(choice)
    }

    /// Strict, unlike `SetupProgress` itself, which has to make do with whatever is in the file.
    private struct SetupReport: Decodable {
        let step: SetupStep?
        let isComplete: Bool
    }

    private func saveSetup(_ request: BridgeRequest) -> Reply {
        guard request.keys == ["step", "isComplete"], let report = try? JSONDecoder().decode(SetupReport.self, from: request.paramsJSON) else {
            return .failure(BridgeFailure(Hi75Error.invalidParams(AppStrings.needsSetupProgress)))
        }
        do { try setup.save(SetupProgress(step: report.step, isComplete: report.isComplete)) } catch { return .failure(BridgeFailure(error)) }
        return Self.success([String: String]())
    }

    private static func success(_ reply: some Encodable) -> Reply {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do { return .success(String(decoding: try encoder.encode(reply), as: UTF8.self)) } catch { return .failure(BridgeFailure(error)) }
    }

    private func run(_ request: BridgeRequest) -> Reply {
        guard !isClosed else { return .failure(.closing) }
        do {
            let reply = try controller.handle(method: request.method, paramsJSON: request.paramsJSON)
            return .success(String(decoding: reply, as: UTF8.self))
        } catch { return .failure(BridgeFailure(error)) }
    }
}
