import Foundation
import Hi75Core

/// All that the menu has of `BridgeService`: messages as the page sends them, and what to show.
protocol MenuService: AnyObject, Sendable {
    func accept(_ messageBody: Any, from caller: WriteNews.Caller, completion: @escaping @Sendable (BridgeService.Reply) -> Void)
    func menuWireless() -> (state: WirelessStateReply, age: TimeInterval?)
    func menuOpened(isAgain: Bool, completion: @escaping @Sendable () -> Void)
    func menuClosed()
    func menuObstacle() -> MenuObstacle?
}

extension BridgeService: MenuService {}

/// Behind the item in the menu bar: asks when the menu opens, says what is in it, and passes on what is
/// chosen. It goes through `BridgeService` as the page does, and has no other way to the keyboard.
@MainActor
public final class MenuDesk {
    /// Calls back after so many seconds, also while a menu is open.
    public typealias Later = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void

    /// How long anything can be chosen by what was read. Nothing is read because this has passed: the menu
    /// says that it has to be opened again.
    static let longestAge: TimeInterval = 30

    private let service: any MenuService
    private let later: Later
    private let uptime: () -> TimeInterval
    private let date: () -> Date
    private let onChange: () -> Void
    private var facts = MenuFacts()
    /// When the settings came over the cable, by the clock of `uptime`.
    private var stateReadAt: TimeInterval?
    private var isOpen = false
    /// Which round of questions the answers have to be for.
    private var round = 0
    /// The answers that are still to come.
    private var open: Set<String> = []
    /// Stays until an open menu has shown it and is closed, or until something chosen in the menu goes well.
    /// What goes well elsewhere says nothing about it.
    private var failure: (text: LocalizedText, wasShown: Bool)?
    /// Whether somebody can see on the page how a change made there ended.
    public var hasWindow = false

    /// `onChange`: what `entries` or `look` says may be another thing now.
    public convenience init(service: BridgeService, later: @escaping Later, onChange: @escaping () -> Void) {
        self.init(from: service, later: later, onChange: onChange)
    }

    init(
        from service: any MenuService, later: @escaping Later, uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        date: @escaping () -> Date = { Date() }, onChange: @escaping () -> Void
    ) {
        (self.service, self.later, self.uptime, self.date, self.onChange) = (service, later, uptime, date, onChange)
    }

    /// Whether answers for the menu that is open are still to come.
    var isAsking: Bool { !open.isEmpty }

    public var entries: [MenuEntry] {
        var facts = facts
        let (wireless, age) = service.menuWireless()
        (facts.wireless, facts.isFresh) = (wireless, age != nil)
        facts.isOld = self.age.map { $0 >= Self.longestAge } ?? false
        facts.isAsking = isAsking
        facts.obstacle = service.menuObstacle()
        facts.failure = failure?.text
        return facts.entries
    }

    /// Of the settings the menu goes by; nil while there are none for this opening.
    private var age: TimeInterval? {
        facts.status?.connection == .wired ? stateReadAt.map { uptime() - $0 } : service.menuWireless().age
    }

    public var look: ItemLook { ItemLook(service.menuWireless().state, hasFailed: failure != nil, now: date()) }

    /// The menu opens. It is there at once, with what is known, and is told when the answers come: the
    /// cable is asked now and at no other time, and without it the keyboard, unless that was done just now.
    public func menuOpened() {
        isOpen = true
        failure?.wasShown = true
        ask(isAgain: false)
    }

    public func menuClosed() {
        isOpen = false
        service.menuClosed()
        guard failure?.wasShown == true else { return }
        failure = nil
        onChange()
    }

    /// `isAgain`: the menu is open, and what it goes by is no longer true, because something was written.
    private func ask(isAgain: Bool) {
        round += 1
        let current = round
        open = ["wireless", "status"]
        (facts.state, facts.stateError, stateReadAt) = (nil, nil, nil)
        service.menuOpened(isAgain: isAgain) { [weak self] in Task { @MainActor in self?.end("wireless", of: current) } }
        ask(current, "status", StatusReply.self) { desk, result in
            switch result {
            case .success(let status): (desk.facts.status, desk.facts.statusError) = (status, nil)
            case .failure(let failure): desk.facts.statusError = failure.message
            }
            guard desk.facts.statusError == nil, desk.facts.status?.connection == .wired, desk.facts.status?.model != nil else { return }
            desk.open.insert("readState")
            desk.ask(current, "readState", StateReply.self) { desk, result in
                switch result {
                case .success(let state): (desk.facts.state, desk.stateReadAt) = (state, desk.uptime())
                case .failure(let failure): desk.facts.stateError = failure.message
                }
            }
        }
        watchAge(of: current, after: Self.longestAge)
        onChange()
    }

    /// Has an open menu drawn once more when what it goes by is old. Asks for nothing.
    private func watchAge(of current: Int, after seconds: TimeInterval) {
        later(seconds) { [weak self] in
            guard let self, isOpen, round == current else { return }
            let left = Self.longestAge - (age ?? 0)
            if left > 0 { watchAge(of: current, after: max(left, 0.1)) } else { onChange() }
        }
    }

    private func ask<Answer: Decodable & Sendable>(
        _ round: Int, _ method: String, _ type: Answer.Type, then take: @escaping @MainActor @Sendable (MenuDesk, Result<Answer, BridgeFailure>) -> Void
    ) {
        service.accept(["method": method], from: .menu) { reply in
            let answer = reply.flatMap { json in
                Result { try JSONDecoder().decode(type, from: Data(json.utf8)) }.mapError { BridgeFailure($0) }
            }
            Task { @MainActor [weak self] in
                guard let self, self.round == round else { return }
                take(self, answer)
                self.end(method, of: round)
            }
        }
    }

    private func end(_ what: String, of round: Int) {
        guard self.round == round else { return }
        open.remove(what)
        onChange()
    }

    /// Something was chosen, from a menu that was drawn a moment ago: it counts if it would be offered now.
    public func pick(_ request: LightingRequest) {
        guard entries.contains(where: { $0.offers(request) }) else {
            let reason = service.menuObstacle()?.reason.text ?? AppStrings.menuOutOfDate
            return fail(PageText.notSaved.text(["reason": reason]), wasShown: false)
        }
        service.accept(request.message, from: .menu) { reply in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let failure = Self.failure(of: reply, request.method) { return self.fail(failure, wasShown: self.isOpen) }
                self.failure = nil
                self.onChange()
            }
        }
    }

    private func fail(_ text: LocalizedText, wasShown: Bool) {
        failure = (text, wasShown)
        onChange()
    }

    /// Of any write there is, made here or on the page; see `BridgeService.observeWrites`. How one that was
    /// chosen here has ended comes with its reply.
    public func hasHeard(_ news: WriteNews) {
        if news.caller == .page, !hasWindow, let failure = news.end.flatMap({ Self.failure(of: $0, news.method) }) { fail(failure, wasShown: isOpen) }
        if news.isOver, isOpen { ask(isAgain: true) } else { onChange() }
    }

    /// The window went away with something the user chose in it, and it is not on the keyboard.
    public func hasLostAChoice() { fail(AppStrings.choiceNotSent, wasShown: isOpen) }

    /// What the page would say. Over Bluetooth a change may be sent and still not take effect; that is
    /// no error for the page, which shows how it ended.
    static func failure(of end: BridgeService.Reply, _ method: String, time: (Language, String) -> String = time) -> LocalizedText? {
        switch end {
        case .failure(let failure):
            guard method == Controller.lightingMethod else { return failure.message }
            return PageText.notSaved.text(["reason": failure.message])
        case .success(let json):
            guard method == AppMethod.bluetoothLighting.rawValue,
                let answer = try? JSONDecoder().decode(BluetoothLightingAnswer.self, from: Data(json.utf8)), !answer.isUnchanged,
                let last = answer.wireless.bluetoothLighting.last, !last.outcome.isDone
            else { return nil }
            return outcome(last.outcome).text(["time": LocalizedText { time($0, last.time) }])
        }
    }

    private static func outcome(_ outcome: BluetoothLightingOutcome) -> PageText {
        switch outcome {
        case .applied: .airOutcomeApplied
        case .sent: .airOutcomeSent
        case .notApplied: .airOutcomeNotApplied
        case .notConfirmed: .airOutcomeNotConfirmed
        case .changed: .airOutcomeChanged
        case .held: .airOutcomeHeld
        case .unexpected: .airOutcomeUnexpected
        }
    }

    /// Day and time, the way the language writes them.
    nonisolated static func time(_ language: Language, _ iso: String) -> String {
        guard let date = try? Date(iso, strategy: .iso8601) else { return iso }
        let locale = Locale(identifier: language == .vi ? "vi_VN" : "en_US")
        return date.formatted(Date.FormatStyle(date: language == .vi ? .numeric : .abbreviated, time: .shortened, locale: locale))
    }
}
