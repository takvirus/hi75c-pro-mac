import Foundation
import Hi75Core

/// A change of the lighting as it is asked for: the method and the numbers, the same ones the page sends
/// for the same click. What becomes of it is up to `BridgeService`, for the one as for the other.
public struct LightingRequest: Equatable, Sendable {
    let method: String
    let params: [String: Int]

    var message: [String: Any] { ["method": method, "params": params] }
}

/// One line of the menu. Made of values, so that a test can walk through a menu nobody has opened.
public struct MenuEntry: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case none, openWindow, quit
        case change(LightingRequest)
    }

    public var title: LocalizedText?
    public var isEnabled = false
    public var isTicked = false
    public var action = Action.none
    /// Nil: no submenu.
    public var children: [MenuEntry]?

    /// Without a title: a line between two groups.
    static let separator = MenuEntry()

    /// Whether this line, or one below it, can be chosen and asks for just this.
    func offers(_ request: LightingRequest) -> Bool {
        isEnabled && (action == .change(request) || children?.contains { $0.offers(request) } == true)
    }

    /// A menu is as wide as its longest line, so a sentence is given several. No word is cut.
    public static func lines(of title: String, width: Int = 58) -> [String] {
        title.split(separator: " ").reduce(into: [String]()) { lines, word in
            if let last = lines.last, last.count + 1 + word.count <= width { lines[lines.count - 1] = last + " " + word } else { lines.append(String(word)) }
        }
    }
}

/// What the item in the menu bar looks like.
public struct ItemLook: Equatable, Sendable {
    /// Up to here the battery is worth a word.
    static let lowBattery = 20
    /// A reading older than this says nothing about now: over 2.4G nobody notices that the keyboard was charged.
    static let longestAge: TimeInterval = 60 * 60

    static func isRecent(_ reading: Date, at now: Date) -> Bool { abs(now.timeIntervalSince(reading)) < longestAge }

    /// "15%", or nothing.
    public let text: String
    /// The last change did not work out.
    public let isWarning: Bool

    public init(_ wireless: WirelessStateReply, hasFailed: Bool, now: Date) {
        let battery = wireless.isSeen ? wireless.battery : nil
        let isRecent = battery.flatMap { try? Date($0.readAt, strategy: .iso8601) }.map { Self.isRecent($0, at: now) } ?? false
        text = battery.flatMap { isRecent && !$0.isOnUSBPower && $0.percent <= Self.lowBattery ? "\($0.percent)%" : nil } ?? ""
        isWarning = hasFailed
    }
}

/// Everything the menu is made from. The order in which it looks at things is that of the page: see
/// `chooseView` and `chooseWirelessView` in `app.js`. A test holds the two against each other.
struct MenuFacts {
    var status: StatusReply?
    var statusError: LocalizedText?
    /// The latest `readState`, while the cable is in.
    var state: StateReply?
    var stateError: LocalizedText?
    var wireless = WirelessStateReply.off
    /// The answers to what was asked when the menu opened are not all there. Until then nothing can be
    /// changed: a change of the brightness names the effect, and what was known before may be out of date.
    var isAsking = false
    /// Without the cable: the settings were read for this opening of the menu.
    var isFresh = false
    /// It is too long ago for anything to be chosen by them.
    var isOld = false
    /// See `BridgeService.menuObstacle`.
    var obstacle: MenuObstacle?
    /// What became of the last change, until one goes well.
    var failure: LocalizedText?

    /// The effects of the page, in its order.
    static let effects: [(id: Int, name: PageText)] = [
        (0, .effectOff), (1, .effectFixedOn), (2, .effectBreathe), (3, .effectRainbow), (4, .effectFlashAway), (5, .effectRaindrops),
        (6, .effectRainbowWheel), (7, .effectRipples), (8, .effectStars), (10, .effectSnake), (11, .effectNeon), (12, .effectReaction),
        (13, .effectSineWave), (15, .effectWindmill), (16, .effectWaterfall), (17, .effectBlossoming), (gameMode, .effectGame),
    ]
    private static let gameMode = 18
    private static let supportedModel = "A3"

    private var isWired: Bool { status?.connection == .wired }
    private var isBluetooth: Bool { wireless.link == .bluetooth }

    /// What can be changed, and the way to change it.
    struct Controls: Equatable {
        let method: String
        /// The number the keyboard gave, which may be no effect.
        let effectID: Int?
        /// The one to tick.
        let shownEffect: Int?
        /// Nil: the effect has none, or it was not read.
        let brightness: Int?
        let brightnessMax: Int
        /// Those the page does not let choose here.
        let missing: Set<Int>
    }

    /// Either the controls, or why there are none.
    var controls: Result<Controls, MenuReason> {
        if statusError != nil { return .failure(.statusFailed) }
        guard let status else { return .failure(.looking) }
        if !isWired, wireless.isSeen { return overTheAir(status.calibration) }
        guard isWired else { return .failure(.unplugged) }
        guard status.model == Self.supportedModel else { return .failure(status.model == nil ? .modelUnknown : .modelOther) }
        guard let calibration = status.calibration else { return .failure(.notCalibrated) }
        guard let state else { return .failure(stateError == nil ? .reading : .readFailed) }
        guard state.trailerOK else { return .failure(.notWhole) }
        guard let slots = state.slots else { return .failure(.noSlots) }
        return .success(Controls(
            method: Controller.lightingMethod, effectID: state.effectId, shownEffect: state.effectId,
            brightness: Self.isAdjustable(state.effectId) ? slots.first { $0.effect == state.effectId }?.brightness : nil,
            brightnessMax: calibration.brightnessMax, missing: []))
    }

    private static func isAdjustable(_ effect: Int) -> Bool { effect != 0 && effects.contains { $0.id == effect } }

    /// The settings the app knows, which over Bluetooth are more than came with the last read.
    private var known: WirelessStateReply.Config? {
        let air = wireless.bluetoothLighting
        return isBluetooth && air.isOn && [.ready, .gameMode, .review].contains(air.state) ? air.known?.config : nil
    }

    private func overTheAir(_ calibration: CalibrationReply?) -> Result<Controls, MenuReason> {
        guard wireless.access == WirelessAccess.granted.name else { return .failure(.noAccess) }
        let known = known
        guard let config = known ?? wireless.config else {
            return .failure(wireless.isReading ? .reading : .noAnswer)
        }
        guard let calibration else { return .failure(.wirelessNotCalibrated) }
        if isBluetooth {
            let air = wireless.bluetoothLighting
            guard air.isOn else { return .failure(.bluetoothOff) }
            guard known != nil, air.isWritable else { return .failure(Self.reason(air.state)) }
        } else {
            guard wireless.isWriteOn else { return .failure(.receiverOff) }
        }
        // Over 2.4G the effect goes along with a change of the brightness, and an old one would be put back.
        guard !wireless.isReading else { return .failure(.reading) }
        guard isFresh else { return .failure(.noAnswer) }
        guard isBluetooth || wireless.isWritable else { return .failure(.notWhole) }
        // The number and the flag of the game mode have to agree, or it is no telling which effect it is.
        let shown = Self.effects.first { $0.id == config.effectId && config.gameFlag == ($0.id == Self.gameMode ? 1 : 0) }?.id
        return .success(Controls(
            method: (isBluetooth ? AppMethod.bluetoothLighting : .receiverLighting).rawValue, effectID: config.effectId, shownEffect: shown,
            brightness: shown.map(Self.isAdjustable) == true ? config.slot?.brightness : nil, brightnessMax: calibration.brightnessMax,
            missing: isBluetooth ? [Self.gameMode] : []))
    }

    private static func reason(_ state: BluetoothLightingReply.State) -> MenuReason {
        switch state {
        case .locked: .airLocked
        case .unsaved: .airUnsaved
        case .ready, .held, .none, .stale: .airUnknown
        case .review: .airReview
        case .gameMode: .airGameMode
        }
    }

    // MARK: The menu

    var entries: [MenuEntry] {
        var controls = controls
        // What stands in the way for good is said at once; only what could be changed has to wait.
        if case .success = controls, isAsking { controls = .failure(.reading) }
        // Nor does it help to know that the window is busy when there is nothing to change anyway.
        if let obstacle {
            switch controls {
            case .success, .failure(.looking), .failure(.reading): controls = .failure(obstacle.reason)
            case .failure: break
            }
        }
        if case .success = controls, isOld { controls = .failure(.old) }
        var lines = [failure, connection].compactMap { $0 }.map { MenuEntry(title: $0) }
        var changes: (effects: [MenuEntry], levels: [MenuEntry]) = ([], [])
        switch controls {
        case .success(let controls): changes = (Self.effects(controls), Self.levels(controls))
        case .failure(let reason): lines.append(MenuEntry(title: reason.text))
        }
        return lines + [
            .separator,
            MenuEntry(title: PageText.lightEffects.text, isEnabled: !changes.effects.isEmpty, children: changes.effects),
            MenuEntry(title: PageText.brightness.text, isEnabled: !changes.levels.isEmpty, children: changes.levels),
            .separator,
            MenuEntry(title: AppStrings.openApp, isEnabled: true, action: .openWindow),
            MenuEntry(title: MenuText.quit.text, isEnabled: true, action: .quit),
        ]
    }

    /// Choosing what is there already does nothing, as on the page.
    private static func effects(_ controls: Controls) -> [MenuEntry] {
        effects.map { id, name in
            MenuEntry(
                title: name.text, isEnabled: !controls.missing.contains(id), isTicked: id == controls.shownEffect,
                action: id == controls.effectID || controls.missing.contains(id) ? .none : .change(.init(method: controls.method, params: ["effectId": id])))
        }
    }

    private static func levels(_ controls: Controls) -> [MenuEntry] {
        guard let effect = controls.effectID, let current = controls.brightness else { return [] }
        return (0...controls.brightnessMax).map { level in
            MenuEntry(
                title: level == 0 ? PageText.off.text : LocalizedText(verbatim: String(level)), isEnabled: true, isTicked: level == current,
                action: level == current ? .none : .change(.init(method: controls.method, params: ["effectId": effect, "brightness": level])))
        }
    }

    /// The keyboard and its battery, as at the top of the page.
    var connection: LocalizedText {
        guard isWired || wireless.isSeen || status != nil else { return PageText.connectionLooking.text }
        if isWired { return PageText.connectionWired.text }
        guard wireless.isSeen else { return PageText.connectionNone.text }
        guard wireless.access == WirelessAccess.granted.name else { return PageText.setupBluetoothDenied.text }
        let link: PageText = isBluetooth ? .connectionBluetooth : wireless.lastRead == .noAnswer ? .connectionReceiverSilent : .connectionReceiver
        guard let battery = wireless.battery else { return link.text }
        let percent = LocalizedText(verbatim: String(battery.percent))
        let number = ["percent": percent, "value": percent]
        let level: PageText = battery.percent > 100 ? .batteryUnknown
            : battery.isOnUSBPower ? battery.percent == 0 ? .batteryOnPower : .batteryPercentOnPower : .batteryPercent
        let text = level.text(number)
        return LocalizedText.joined([link.text, battery.isOld ? PageText.pillOld.text(["text": text]) : text], by: " · ")
    }
}

extension LocalizedText {
    static func joined(_ texts: [LocalizedText], by separator: String) -> LocalizedText {
        LocalizedText { language in texts.map { $0[language] }.joined(separator: separator) }
    }
}
