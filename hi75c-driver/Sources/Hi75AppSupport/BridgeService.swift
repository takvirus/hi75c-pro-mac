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
    /// Both sides may write, and never at the same time.
    static let menuIsWriting = BridgeFailure(code: "menu_writing", message: AppStrings.menuIsWriting)
    static let writeUnderWay = BridgeFailure(code: "write_under_way", message: AppStrings.writeUnderWay)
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
    /// Whether the app stays in the menu bar, and opens at login. Only the switches change anything, and
    /// nothing of the keyboard.
    case appState, appSetMenuBar, appSetOpenAtLogin
    /// The page has choices it has not sent yet, or is in the middle of something with the keyboard; or no
    /// longer. Changes nothing but what the menu of the item in the menu bar may do, and when the app may end
    /// or start anew by itself.
    case pageBusy
}

extension AppMethod {
    /// Whether it may write to the keyboard. A method that is added has to say so.
    var changesKeyboard: Bool {
        switch self {
        case .labRun, .receiverLighting, .labBluetoothRun, .bluetoothLighting: true
        case .wirelessState, .labState, .labSetShown, .labSetWrites, .labCensusStart, .labCensusStop, .labSetBluetoothWrites,
            .labSetBluetoothLighting, .bluetoothLightingReview, .wirelessRefresh, .wirelessAskForAccess, .wirelessOpenSettings,
            .setLanguage, .saveSetup, .reopenApp, .appState, .appSetMenuBar, .appSetOpenAtLogin, .pageBusy: false
        }
    }
}

/// A write that was accepted, or one that ended.
public struct WriteNews: Sendable {
    public enum Caller: Sendable { case page, menu }
    public let caller: Caller
    /// How it ended; nil: it was accepted just now.
    let end: BridgeService.Reply?
    public var isOver: Bool { end != nil }
    let method: String
    /// How many are under way now, this one included until it ends.
    public let underWay: Int
}

/// Why the menu may not change anything now, whatever the keyboard says.
enum MenuObstacle: CaseIterable, Sendable {
    case writing
    /// See `AppMethod.pageBusy`.
    case pageBusy
    /// The setup guide is open, or was never gone through.
    case setup

    var reason: MenuReason {
        switch self {
        case .writing: .writing
        case .pageBusy: .pageBusy
        case .setup: .setup
        }
    }
}

/// The only way to the keyboard, for the page and for the menu of the item in the menu bar: checks who is
/// asking and what for, then runs `Controller.handle` on one serial queue, away from the main thread.
public final class BridgeService: Sendable {
    public typealias Reply = Result<String, BridgeFailure>

    public enum Access: Sendable {
        case full
        /// For unattended checks. A list of what is allowed, so a new method starts out refused.
        case readOnly

        func permits(_ method: String) -> Bool {
            switch self {
            case .full: return true
            case .readOnly: return ["status", "readState", "listBackups", "wirelessState", "labState", "setLanguage", "appState", "pageBusy"].contains(method)
            }
        }
    }

    private let controller: Controller
    private let access: Access
    private let wireless: WirelessMonitor?
    private let language: LanguageSetting
    private let setup: SetupSetting
    private let menuBar: MenuBarSetting
    private let openSettings: @Sendable () -> Void
    private let reopen: @Sendable () -> Void
    private let queue = DispatchQueue(label: "local.hi75c.pro.keyboard", qos: .userInitiated)
    /// Touched only on `queue`.
    nonisolated(unsafe) private var isClosed = false
    /// macOS may take its time over the login items.
    private let appQueue = DispatchQueue(label: "local.hi75c.pro.app", qos: .userInitiated)
    private let lock = NSLock()
    /// Touched only under `lock`.
    nonisolated(unsafe) private var writes: [WriteNews.Caller: Int] = [:]
    nonisolated(unsafe) private var page = PageReport()
    /// The item is on its way out, and nothing is begun in its menu any more.
    nonisolated(unsafe) private var isItemLeaving = false
    nonisolated(unsafe) private var onPage: (@Sendable () -> Void)?
    nonisolated(unsafe) private var onWrite: (@Sendable (WriteNews) -> Void)?

    /// `openSettings` shows the page of System Settings where the permission is given. `reopen` quits
    /// the app and opens it again.
    public init(
        controller: Controller, access: Access, wireless: WirelessMonitor?, language: LanguageSetting,
        setup: SetupSetting, menuBar: MenuBarSetting = MenuBarSetting(store: nil, loginItem: nil), openSettings: @escaping @Sendable () -> Void, reopen: @escaping @Sendable () -> Void
    ) {
        self.controller = controller
        self.access = access
        self.wireless = wireless
        self.language = language
        self.setup = setup
        self.menuBar = menuBar
        self.openSettings = openSettings
        self.reopen = reopen
    }

    /// `completion` is called exactly once: right away for a refusal, otherwise on a queue.
    public func submit(_ messageBody: Any, from sender: BridgeSender, completion: @escaping @Sendable (Reply) -> Void) {
        guard sender.isTrusted else { return completion(.failure(.untrustedSender)) }
        accept(messageBody, from: .page, completion: completion)
    }

    /// The page's messages, once it is known that they are the page's, and those of the menu, which are the
    /// same ones: nothing below tells the two apart but `admit` and the news about the writes.
    func accept(_ messageBody: Any, from caller: WriteNews.Caller, completion: @escaping @Sendable (Reply) -> Void) {
        let request: BridgeRequest
        do { request = try BridgeRequest(messageBody: messageBody) } catch {
            return completion(.failure(BridgeFailure(error)))
        }
        guard access.permits(request.method) else { return completion(.failure(.readOnly)) }
        let method = request.method
        guard AppMethod(rawValue: method)?.changesKeyboard ?? Controller.changesKeyboard(method) else { return run(request, completion: completion) }
        if let refusal = admit(caller) { return completion(.failure(refusal)) }
        tell(caller, method, nil)
        run(request) { [self] reply in
            completion(reply)
            lock.withLock { writes[caller, default: 0] -= 1 }
            tell(caller, method, reply)
        }
    }

    /// The page and the menu keep out of each other's way here, and nowhere else: what either of them shows
    /// may be a moment old. A write that is let in counts from here on.
    private func admit(_ caller: WriteNews.Caller) -> BridgeFailure? {
        let isSetUp = isSetUp
        return lock.withLock {
            switch caller {
            case .page: if writes[.menu, default: 0] > 0 { return .menuIsWriting }
            case .menu:
                if let obstacle = obstacle(isSetUp) { return BridgeFailure(code: "not_now", message: obstacle.reason.text) }
            }
            writes[caller, default: 0] += 1
            return nil
        }
    }

    private var isSetUp: Bool { setup.current.isComplete && setup.current.step == nil }

    /// Only under `lock`.
    private func obstacle(_ isSetUp: Bool) -> MenuObstacle? {
        isItemLeaving || writes.values.contains { $0 > 0 } ? .writing : page.isOn ? .pageBusy : isSetUp ? nil : .setup
    }

    /// What the menu shows. `accept` looks again.
    func menuObstacle() -> MenuObstacle? {
        let isSetUp = isSetUp
        return lock.withLock { obstacle(isSetUp) }
    }

    /// Whether anything is being written, or waits for its turn.
    public var isWriting: Bool { lock.withLock { writes.values.contains { $0 > 0 } } }

    /// The same, or the page is in the middle of something. Then the app does not start anew by itself.
    public var isBusy: Bool { lock.withLock { page.isOn || writes.values.contains { $0 > 0 } } }

    /// The page is no longer there, or begins anew, and with it goes what it was busy with. Returns whether
    /// something was chosen on it that it had not sent.
    @discardableResult
    public func pageIsGone() -> Bool { report(PageReport()).hasChoices }

    /// `onPage` is called when the page has begun something or is done with it, on whichever thread that is.
    public func observePage(_ onPage: (@Sendable () -> Void)?) { lock.withLock { self.onPage = onPage } }

    /// Returns what was reported before.
    private func report(_ new: PageReport) -> PageReport {
        let (old, onPage) = lock.withLock {
            defer { page = new }
            return (page, self.onPage)
        }
        if old != new { onPage?() }
        return old
    }

    /// `onWrite` is called for every write that is accepted and for its end, on whichever thread that is.
    public func observeWrites(_ onWrite: (@Sendable (WriteNews) -> Void)?) { lock.withLock { self.onWrite = onWrite } }

    private func tell(_ caller: WriteNews.Caller, _ method: String, _ end: Reply?) {
        let (count, onWrite) = lock.withLock { (writes.values.reduce(0, +), self.onWrite) }
        onWrite?(WriteNews(caller: caller, end: end, method: method, underWay: count))
    }

    /// For the menu, which sends nothing itself.
    func menuWireless() -> (state: WirelessStateReply, age: TimeInterval?) { wireless?.menuSnapshot() ?? (.off, nil) }
    func menuOpened(isAgain: Bool, completion: @escaping @Sendable () -> Void) {
        guard let wireless else { return completion() }
        wireless.menuOpened(isAgain: isAgain, completion: completion)
    }
    func menuClosed() { wireless?.menuClosed() }

    private func run(_ request: BridgeRequest, completion: @escaping @Sendable (Reply) -> Void) {
        // Not on the queue: these need not wait for the cable, nor hold it up.
        if let method = AppMethod(rawValue: request.method) {
            if method == .labRun || method == .receiverLighting { return write(method, request, completion: completion) }
            if method == .labBluetoothRun { return runOverBluetooth(request, completion: completion) }
            if method == .bluetoothLighting { return lightOverBluetooth(request, completion: completion) }
            if [.appState, .appSetMenuBar, .appSetOpenAtLogin].contains(method) { return runForApp(method, request, completion: completion) }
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

    private struct SwitchChoice: Decodable {
        let isOn: Bool

        static func of(_ request: BridgeRequest) -> SwitchChoice? {
            request.keys == ["isOn"] ? try? JSONDecoder().decode(SwitchChoice.self, from: request.paramsJSON) : nil
        }
    }

    /// What the page is in the middle of. `hasChoices`: something was chosen and is not sent yet, which is lost
    /// with the page. An open dialog and the calibration are nothing of the kind.
    private struct PageReport: Decodable, Equatable {
        var isOn = false
        var hasChoices = false

        static func of(_ request: BridgeRequest) -> PageReport? {
            request.keys == ["isOn", "hasChoices"] ? try? JSONDecoder().decode(PageReport.self, from: request.paramsJSON) : nil
        }
    }

    /// Whether the item may go, which is where a change made in its menu is followed. Decided together with
    /// what `admit` lets in, so that no change begins in the menu between the look and the switch.
    private func letItemGo() -> Bool {
        lock.withLock {
            guard !writes.values.contains(where: { $0 > 0 }) else { return false }
            isItemLeaving = true
            return true
        }
    }

    private func runForApp(_ method: AppMethod, _ request: BridgeRequest, completion: @escaping @Sendable (Reply) -> Void) {
        let choice = SwitchChoice.of(request)
        guard method == .appState ? request.hasNoParams : choice != nil else {
            let what = method == .appState ? AppStrings.takesNoKeys(method.rawValue) : AppStrings.needsSwitch
            return completion(.failure(BridgeFailure(Hi75Error.invalidParams(what))))
        }
        appQueue.async { [self] in
            do {
                if method == .appSetMenuBar, choice?.isOn == false, !letItemGo() { throw BridgeFailure.writeUnderWay }
                defer { lock.withLock { isItemLeaving = false } }
                if let choice { method == .appSetMenuBar ? try menuBar.setKeepInMenuBar(choice.isOn) : try menuBar.setOpenAtLogin(choice.isOn) }
                completion(Self.success(menuBar.state()))
            } catch { completion(.failure(BridgeFailure(error))) }
        }
    }

    private func setWrites(_ method: AppMethod, _ request: BridgeRequest) -> Reply {
        guard let choice = SwitchChoice.of(request) else {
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
        if method == .pageBusy {
            guard let new = PageReport.of(request) else { return .failure(BridgeFailure(Hi75Error.invalidParams(AppStrings.needsPageBusy))) }
            _ = report(new)
            return Self.success([String: String]())
        }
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
            .bluetoothLighting, .labSetShown, .appState, .appSetMenuBar, .appSetOpenAtLogin, .pageBusy: break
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
