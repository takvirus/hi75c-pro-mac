import WebKit
import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

extension MenuEntry {
    /// This line and every one below it, with the lines above each.
    fileprivate func walk(_ path: [String] = []) -> [(path: [String], entry: MenuEntry)] {
        let here = path + [title?.en ?? "―"]
        return [(here, self)] + (children ?? []).flatMap { $0.walk(here) }
    }
    fileprivate var request: LightingRequest? { if case .change(let request) = action { request } else { nil } }

    /// As it is seen: `[ ]` cannot be chosen, `✓` is ticked, `▸` has more behind it.
    fileprivate func lines(_ language: Language, _ depth: Int = 0) -> [String] {
        let space = String(repeating: "    ", count: depth)
        guard let title = title?[language] else { return [space + "  ―――"] }
        let mark = (isTicked ? "✓" : " ") + (isEnabled ? "   " : "[ ]")
        let first = MenuEntry.lines(of: title).joined(separator: "\n" + space + "      ")
        return [space + mark + " " + first + (children == nil ? "" : " ▸") + (action == .quit ? "  ⌘Q" : "")]
            + (isEnabled ? (children ?? []).flatMap { $0.lines(language, depth + 1) } : [])
    }
}

/// The menu of the item in the menu bar, held against the page: the same words, the same choices, the same
/// requests, and enabled when the page's control for the same thing is.
@MainActor
final class MenuTests: XCTestCase {
    private var folder: TemporaryFolder!
    private static let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    override func setUp() async throws { folder = try TemporaryFolder() }

    // MARK: Against the page, in WebKit

    /// Runs before the page's scripts: the simulation answers at once instead of after 150 ms. Not with the
    /// timers of WebKit, which come once a second in a view that is in no window.
    private static let hurry = """
        window.soon = (f) => { const c = new MessageChannel(); c.port1.onmessage = () => { c.port1.close(); f(); }; c.port2.postMessage(0); };
        { const wait = (ms, f) => { const end = Date.now() + ms; const step = () => (Date.now() >= end ? f() : soon(step)); soon(step); };
          const real = window.setTimeout; window.setTimeout = (f, ms, ...a) => ([20, 50, 150].includes(ms) ? (wait(ms === 150 ? 0 : ms, () => f(...a)), 0) : real(f, ms, ...a)); }
        """

    /// Brings the simulated keyboard into a state, says what the page shows, and clicks. A write is noted
    /// and refused, so that one click does not change what the next one starts from.
    private static let tools = #"""
        const kb = HI75Bridge.mock.keyboard, real = kb.handle;
        const writers = ['setLighting', 'receiverLighting', 'bluetoothLighting', 'setSleepTimer', 'setKnobMode', 'labRun', 'labBluetoothRun'];
        const T = window.T = { asked: [], isRefusing: false, alter: {} };
        kb.handle = (method, params) => {
          if (!T.isRefusing || !writers.includes(method)) return T.alter[method] ? T.alter[method](real(method, params)) : real(method, params);
          T.asked.push({ method, params });
          throw Object.assign(new Error('refused'), { code: 'usb_error' });
        };
        const wait = (ms) => { const end = Date.now() + ms; return new Promise((r) => { const step = () => (Date.now() >= end ? r() : soon(step)); step(); }); };
        const quiet = async (ms = 90) => {
          let last = Date.now(); const start = last;
          const watch = new MutationObserver(() => { last = Date.now(); });
          watch.observe(document, { subtree: true, childList: true, attributes: true, characterData: true });
          while (Date.now() - last < ms && Date.now() - start < 4000) await wait(15);
          watch.disconnect();
        };
        const look = () => { real('wirelessState'); real('wirelessState'); real('labState', {}); };
        const to = {
          cable() { kb.setWireless({ isOn: false }); kb.setConnected(true); },
          receiver() { kb.setConnected(false); kb.setReceiver(true); kb.setWireless({ isOn: false }); look(); },
          Bluetooth() { to.receiver(); kb.setWireless({ isOn: true }); look(); },
          nothing() { kb.setConnected(false); kb.setReceiver(false); kb.setWireless({ isOn: false }); look(); },
        };
        const effect = (id) => { kb.poke(10, id); kb.poke(9, id === 18 ? 1 : 0); };
        // Each switch goes on only over its own link.
        const allow = (isOn) => { to.receiver(); real('labSetWrites', { isOn }); to.Bluetooth(); real('labSetBluetoothLighting', { isOn }); };
        const reset = () => {
          kb.setModel('A3'); kb.setCalibrated(true); kb.setBackups(true); kb.setBluetoothOutcome('applies'); T.alter = {}; T.isWriting = false;
          hi75Event({ type: 'writing', isOn: false });
          for (const dialog of document.querySelectorAll('dialog[open]')) dialog.close();
          kb.setWireless({ access: 'granted', isAsleep: false, isPartial: false, packets: [0, 1, 5, 8], percent: 87, flags: 1 });
          effect(8); to.receiver(); to.Bluetooth();
          if (real('wirelessState').bluetoothLighting.state === 'review') real('bluetoothLightingReview');
          allow(true); to.cable();
        };
        T.states = {
          'cable': () => {},
          'cable, off': () => effect(0),
          'cable, game mode': () => effect(18),
          'cable, no effect': () => effect(200),
          'cable, not calibrated': () => kb.setCalibrated(false),
          'cable, another model': () => kb.setModel('B7'),
          'nothing': to.nothing,
          'receiver': to.receiver,
          'receiver, off': () => { effect(0); to.receiver(); },
          'receiver, game mode': () => { effect(18); to.receiver(); },
          'receiver, no effect': () => { effect(200); to.receiver(); },
          'receiver, flag and number disagree': () => { effect(8); kb.poke(9, 1); to.receiver(); },
          'receiver, not allowed': () => { allow(false); to.receiver(); },
          'receiver, not calibrated': () => { kb.setCalibrated(false); to.receiver(); },
          'receiver, no permission': () => { kb.setWireless({ access: 'denied' }); to.receiver(); },
          'receiver, asleep': () => { to.nothing(); kb.setWireless({ isAsleep: true }); to.receiver(); },
          'receiver, not whole': () => { to.nothing(); kb.setWireless({ isPartial: true }); to.receiver(); },
          'Bluetooth': to.Bluetooth,
          'Bluetooth, off': () => { effect(0); to.Bluetooth(); },
          'Bluetooth, game mode': () => { effect(18); to.Bluetooth(); },
          'Bluetooth, not allowed': () => { allow(false); to.Bluetooth(); },
          'Bluetooth, not calibrated': () => { kb.setCalibrated(false); to.Bluetooth(); },
          'Bluetooth, no permission': () => { to.Bluetooth(); kb.setWireless({ access: 'denied' }); },
          'Bluetooth, nothing known': () => { to.cable(); kb.setWireless({ isOn: true }); kb.setConnected(false); look(); },
          'Bluetooth, changed on the keyboard': () => { to.Bluetooth(); effect(5); kb.typeKey(); look(); },
          'cable, damaged block': () => { T.alter.readState = (r) => ({ ...r, trailerOK: false, settings: null, slots: null }); },
          'cable, no slots': () => { T.alter.readState = (r) => ({ ...r, slots: null }); },
          'cable, read error': () => { T.alter.readState = () => { throw { code: 'usb_error', message: 'x' }; }; },
          'cable, the guide is open': () => hi75Event({ type: 'setup' }),
          'cable, calibrating again': () => { document.getElementById('tab-keyboard').click(); T.after = async () => { document.getElementById('backups-toggle').click(); await quiet(); document.getElementById('remeasure').click(); }; },
          'cable, written elsewhere': () => { T.isWriting = true; hi75Event({ type: 'writing', isOn: true }); },
          'receiver, reading': () => { to.receiver(); T.alter.wirelessState = (r) => ({ ...r, isReading: true }); },
          'Bluetooth, reading': () => { to.Bluetooth(); T.alter.wirelessState = (r) => ({ ...r, isReading: true }); },
          'Bluetooth, review': () => { to.receiver(); to.Bluetooth(); real('bluetoothLighting', { effectId: 5 }); kb.poke(100, 9); to.receiver(); to.Bluetooth(); },
          'Bluetooth, not saved': () => { to.Bluetooth(); kb.setBluetoothOutcome('unsaved'); real('bluetoothLighting', { effectId: 5 }); },
          'Bluetooth, held': () => { to.Bluetooth(); kb.setBluetoothOutcome('vanishes'); real('bluetoothLighting', { effectId: 5 }); },
          'Bluetooth, locked': () => { to.Bluetooth(); kb.setBluetoothOutcome('corrupts'); real('bluetoothLighting', { effectId: 5 }); },
        };
        T.go = async (change) => {
          try { await T.go2(change); } catch (error) { throw new Error(JSON.stringify(error.message)); } // a refusal of the simulation is no Error
        };
        T.go2 = async (change) => {
          T.isRefusing = false;
          document.getElementById('setup-later')?.checkVisibility() && document.getElementById('setup-later').click();
          kb.poke(100, 4); T.after = null;
          reset(); change();
          hi75Event({ type: 'connection', connection: kb.isConnected() ? 'wired' : 'none' });
          document.getElementById('tab-light').click();
          await quiet();
          if (T.after) { await T.after(); await quiet(); }
        };
        // A state of the table of layout.js, each of which goes on from the one before: the controls are looked
        // at on their tab, and everything is left as it was.
        T.layout = async (name) => {
          await HI75Layout.STATES[name]?.();
          const now = T.facts();
          if (document.getElementById('setup').checkVisibility()) return { controls: [[], []], facts: now };
          const tab = document.querySelector('.tab[aria-selected="true"]'), toggle = document.getElementById('backups-toggle'), isOpen = toggle.getAttribute('aria-expanded') === 'true';
          document.getElementById('tab-light').click();
          await quiet();
          const controls = T.controls();
          tab.click();
          await quiet();
          if (isOpen && toggle.getAttribute('aria-expanded') !== 'true') { toggle.click(); await quiet(); }
          return { controls, facts: now };
        };
        T.start = (link, id) => T.go(() => { effect(id); to[link](); });
        const shown = (name) => [...document.querySelectorAll(`[id^="${name}-"]`)].filter((el) => new RegExp(`^${name}-\\d+$`).test(el.id) && el.checkVisibility());
        const number = (el) => Number(el.id.split('-')[1]);
        T.controls = () => ['effectId', 'brightness'].map((name) => shown(name).map((el) => ({
          id: number(el), name: el.textContent.trim(), isEnabled: !el.disabled, isTicked: el.getAttribute('aria-checked') === 'true' })));
        T.click = async (name) => {
          const found = [];
          T.isRefusing = true;
          for (const id of shown(name).filter((el) => !el.disabled).map(number)) {
            T.asked = [];
            const isTicked = document.getElementById(`${name}-${id}`).getAttribute('aria-checked') === 'true';
            document.getElementById(`${name}-${id}`).click();
            for (let i = 0; i < (isTicked ? 4 : 60) && T.asked.length === 0; i += 1) await wait(5);
            await wait(20); // and the refusal arrives
            found.push({ id, asked: T.asked });
          }
          T.isRefusing = false;
          return found;
        };
        // What the menu would be told: the replies as they are, and what the service would hold against a write.
        const attempt = (method) => { try { const reply = kb.handle(method); return JSON.stringify(method === 'status' ? { ...reply, version: '' } : reply); } catch { return null; } }; // its version is in two languages
        T.facts = () => {
          const isWired = real('status').connection === 'wired';
          const obstacle = T.isWriting ? 'writing' : kb.isPageBusy() ? 'pageBusy' : document.getElementById('setup').checkVisibility() ? 'setup' : null;
          return { status: attempt('status'), wireless: isWired ? null : attempt('wirelessState'), state: isWired ? attempt('readState') : null, obstacle };
        };
        T.said = () => { const text = (el) => el.checkVisibility() ? [...el.childNodes].map((n) => n.nodeType === 3 ? n.data : n.nodeType === 1 ? text(n) : '').join(' ') : ''; return text(document.body).replace(/\s+/g, ' '); };
        return Object.keys(T.states);
        """#

    /// The simulated keyboard as the menu's service, so that `MenuDesk` is in every comparison.
    private struct Facts: Decodable { let status: String?; let wireless: String?; let state: String?; let obstacle: String? }
    private struct Shown: Decodable { let controls: [[Control]]; let facts: Facts }
    private final class Simulation: MenuService, @unchecked Sendable {
        var facts = Facts(status: nil, wireless: nil, state: nil, obstacle: nil)
        var isFresh = true
        var age: TimeInterval = 0
        var asked: [String] = []
        var wireless: WirelessStateReply { facts.wireless.flatMap { try? JSONDecoder().decode(WirelessStateReply.self, from: Data($0.utf8)) } ?? .off }

        func accept(_ messageBody: Any, from caller: WriteNews.Caller, completion: @escaping @Sendable (BridgeService.Reply) -> Void) {
            let method = (messageBody as? [String: Any])?["method"] as? String ?? ""
            asked.append(method)
            let reply = ["status": facts.status, "readState": facts.state][method] ?? nil
            completion(reply.map { .success($0) } ?? .failure(BridgeFailure(code: "x", message: AppStrings.closing)))
        }
        func menuWireless() -> (state: WirelessStateReply, age: TimeInterval?) { (wireless, isFresh ? age : nil) }
        func menuOpened(isAgain: Bool, completion: @escaping @Sendable () -> Void) { completion() }
        func menuClosed() {}
        func menuObstacle() -> MenuObstacle? { ["writing": .writing, "pageBusy": .pageBusy, "setup": .setup][facts.obstacle ?? ""] }
    }

    /// Opens the menu over these facts. The same desk for one state after another, as in the app: what it
    /// still has from the one before must not be in the menu, not even while it asks.
    private func opened(_ desk: MenuDesk, _ simulation: Simulation, _ facts: Facts, _ place: String = "") async throws -> [MenuEntry] {
        desk.menuClosed()
        simulation.facts = facts
        desk.menuOpened()
        XCTAssertEqual(desk.entries.flatMap { $0.walk() }.filter { $0.entry.request != nil }.count, 0, "\(place): before the answers")
        for _ in 0..<500 where desk.isAsking { try await Task.sleep(for: .milliseconds(2)) }
        XCTAssertFalse(desk.isAsking, place)
        return desk.entries
    }
    private func reason(_ entries: [MenuEntry]) -> MenuReason? { MenuReason.allCases.first { reason in entries.contains { $0.title == reason.text } } }
    private struct Control: Decodable, Equatable { let id: Int; let name: String; let isEnabled: Bool; let isTicked: Bool }
    private struct Click: Decodable {
        struct Asked: Decodable, Equatable { let method: String; let params: [String: Int] }
        let id: Int
        let asked: [Asked]
    }

    /// The lines of the two submenus, as the controls of the page they stand for.
    private func controls(_ entries: [MenuEntry], _ language: Language) throws -> [[Control]] {
        let menus = entries.filter { $0.children != nil }
        XCTAssertEqual(menus.map(\.title), [PageText.lightEffects.text, PageText.brightness.text])
        return try menus.enumerated().map { place, menu in
            try XCTUnwrap(menu.children).enumerated().map { index, entry in
                let title = try XCTUnwrap(entry.title)[language]
                let id = place == 0 ? try XCTUnwrap(MenuFacts.effects.first { $0.name.text[language] == title }).id : index
                return Control(id: id, name: title, isEnabled: menu.isEnabled && entry.isEnabled, isTicked: entry.isTicked)
            }
        }
    }

    /// Why nothing can be chosen, state by state; one that is not here can be changed. The menu has its own
    /// short words for it, so this says which.
    private static let reasons: [String: MenuReason] = [
        "cable, not calibrated": .notCalibrated, "cable, another model": .modelOther, "nothing": .unplugged, "cable, damaged block": .notWhole,
        "cable, no slots": .noSlots, "cable, read error": .readFailed, "cable, the guide is open": .setup, "cable, calibrating again": .pageBusy,
        "cable, written elsewhere": .writing, "receiver, reading": .reading, "receiver, not allowed": .receiverOff,
        "receiver, not calibrated": .wirelessNotCalibrated, "receiver, no permission": .noAccess, "receiver, asleep": .noAnswer, "receiver, not whole": .notWhole,
        "Bluetooth, reading": .reading, "Bluetooth, game mode": .airGameMode, "Bluetooth, not allowed": .bluetoothOff,
        "Bluetooth, not calibrated": .wirelessNotCalibrated, "Bluetooth, no permission": .noAccess, "Bluetooth, nothing known": .airUnknown,
        "Bluetooth, changed on the keyboard": .airUnknown, "Bluetooth, held": .airUnknown, "Bluetooth, locked": .airLocked,
        "Bluetooth, review": .airReview, "Bluetooth, not saved": .airUnsaved,
    ]
    /// What stands in the way of the menu alone: the page may show its controls then, and does its own part.
    private static let isOnlyTheMenus: Set<MenuReason> = [.writing, .pageBusy, .setup, .reading]

    /// Returns how many controls are enabled on both, and why there are none.
    private func compare(_ entries: [MenuEntry], _ theirs: [[Control]], _ language: Language, _ place: String) throws -> (enabled: Int, reason: MenuReason?) {
        let ours = try controls(entries, language), reason = reason(entries)
        if let reason, Self.isOnlyTheMenus.contains(reason) {
            XCTAssertEqual(ours, [[], []], "\(place): \(reason)")
            return (0, reason)
        }
        var enabled = 0
        for (index, kind) in ["effects", "levels"].enumerated() {
            let theirsOn = theirs[index].filter(\.isEnabled), oursOn = ours[index].filter(\.isEnabled)
            XCTAssertEqual(oursOn.map(\.id), theirsOn.map(\.id), "\(place): \(kind) that can be chosen, in the same order")
            XCTAssertEqual(oursOn.filter(\.isTicked).map(\.id), theirsOn.filter(\.isTicked).map(\.id), "\(place): \(kind), ticked")
            enabled += oursOn.count
            guard index == 0, !ours[0].isEmpty else { continue }
            let names = Dictionary(uniqueKeysWithValues: theirsOn.map { ($0.id, $0.name) })
            for one in oursOn { XCTAssertTrue(names[one.id]?.contains(one.name) == true, "\(place): “\(one.name)” is “\(names[one.id] ?? "")” on the page") }
            XCTAssertEqual(ours[0].filter { !$0.isEnabled }.map(\.id), theirs[0].filter { !$0.isEnabled }.map(\.id), place)
        }
        if let reason { XCTAssertEqual(entries.filter { $0.title == reason.text }.count, 1, "\(place): it says why, once") }
        XCTAssertEqual(reason == nil, !ours[0].isEmpty, "\(place): either the choices or why there are none")
        return (enabled, reason)
    }

    func testTheMenuIsEnabledExactlyWhenThePageIs() async throws {
        var enabled = 0, seen: Set<MenuReason> = []
        for language in Language.allCases {
            var page = try await PageLayoutTests.open(language.rawValue, in: TemporaryFolder(), script: Self.hurry)
            let states = try await page.run([String].self, Self.tools)
            XCTAssertEqual(Set(Self.reasons.keys).subtracting(states), [], "control: they are all there")
            let simulation = Simulation(), desk = MenuDesk(from: simulation, later: { _, _ in }) {}
            for state in states {
                _ = try await page.run(Bool.self, "await T.go(T.states[state]); return true", ["state": state])
                let shown = try await page.run(Shown.self, "const facts = T.facts(); return { controls: T.controls(), facts }"), place = "\(language), \(state)"
                let found = try compare(await opened(desk, simulation, shown.facts, place), shown.controls, language, place)
                XCTAssertEqual(found.reason, Self.reasons[state], place)
                enabled += found.enabled
                if let reason = found.reason { seen.insert(reason) }
                guard [.airLocked, .airUnsaved].contains(found.reason) else { continue }
                // Nothing on this page undoes those two.
                page = try await PageLayoutTests.open(language.rawValue, in: TemporaryFolder(), script: Self.hurry)
                _ = try await page.run([String].self, Self.tools)
            }
            XCTAssertGreaterThan(states.count, 35, "control")
            XCTAssertEqual(Set(simulation.asked), ["status", "readState"])
        }
        print("menu against page: \(enabled) controls enabled on both, \(seen.count) of \(MenuReason.allCases.count) reasons seen")
        XCTAssertGreaterThan(enabled, 300, "control")
        // A new reason is in one of the states above, or here with why not.
        XCTAssertEqual(Set(MenuReason.allCases).subtracting(seen), [
            .looking, .statusFailed, // of the moment before the first answer, and of a refusal: `testEveryLineThatCanWrite`
            .old, // of a menu that is open for long: `testAnOpenMenuGrowsOld`
            .modelUnknown, // the simulation always knows its model
        ])
    }

    /// The table of the page itself, `STATES` in layout.js: a state that is added there is compared here.
    func testTheMenuGoesWithThePageThroughItsOwnStates() async throws {
        let page = try await PageLayoutTests.open("vi", in: folder, script: Self.hurry)
        _ = try await page.run([String].self, Self.tools)
        let states = try await page.run([String].self, "return Object.keys(HI75Layout.STATES)").filter { !$0.hasPrefix("shortcuts") }
        XCTAssertGreaterThan(states.count, 30, "control")
        let simulation = Simulation(), desk = MenuDesk(from: simulation, later: { _, _ in }) {}
        var enabled = 0, reasons: [String: Int] = [:]
        for state in states {
            let shown = try await page.run(Shown.self, "return T.layout(state)", ["state": state])
            let found = try compare(await opened(desk, simulation, shown.facts, state), shown.controls, .vi, state)
            enabled += found.enabled
            reasons[found.reason.map { "\($0)" } ?? "none", default: 0] += 1
        }
        print("menu against the page's own \(states.count) states: \(enabled) controls enabled on both; in the way: \(reasons.sorted { $0.key < $1.key })")
        XCTAssertGreaterThan(enabled, 100, "control")
        XCTAssertGreaterThan(reasons["none"] ?? 0, 5, "control")
    }

    /// Every state and both languages: a menu is as wide as its longest line.
    func testEveryReasonIsOneShortLine() {
        XCTAssertGreaterThan(MenuReason.allCases.count, 20, "control")
        for reason in MenuReason.allCases {
            for language in Language.allCases {
                let text = reason.text[language]
                XCTAssertTrue((8...60).contains(text.count), "\(reason): \(text.count): \(text)")
            }
        }
        XCTAssertEqual(Set(MenuReason.allCases.map(\.text.en)).count, MenuReason.allCases.count, "each says something else")
    }

    /// For every effect and every level on each link: the request of the menu is that of the page, to the byte.
    func testTheMenuAsksForWhatThePageAsksFor() async throws {
        let page = try await PageLayoutTests.open("vi", in: folder, script: Self.hurry)
        _ = try await page.run([String].self, Self.tools)
        var compared: [String: Int] = [:]
        let simulation = Simulation(), desk = MenuDesk(from: simulation, later: { _, _ in }) {}
        func bytes(_ method: String, _ params: [String: Int]) throws -> Data {
            let request = try BridgeRequest(messageBody: ["method": method, "params": params])
            let object = try JSONSerialization.jsonObject(with: request.paramsJSON)
            return try JSONSerialization.data(withJSONObject: ["method": request.method, "params": object], options: .sortedKeys)
        }
        for link in ["cable", "receiver", "Bluetooth"] {
            for (start, _) in MenuFacts.effects where !(link == "Bluetooth" && start == 18) {
                _ = try await page.run(Bool.self, "await T.start(link, id); return true", ["link": link, "id": start])
                let menus = try await opened(desk, simulation, page.run(Facts.self, "return T.facts()")).filter { $0.children != nil }
                for (index, name) in ["effectId", "brightness"].enumerated() {
                    let clicks = try await page.run([Click].self, "return T.click(name)", ["name": name])
                    let lines = (menus[index].children ?? []).filter(\.isEnabled)
                    XCTAssertEqual(lines.count, clicks.count, "\(link), \(start), \(name)")
                    if index == 0 { XCTAssertEqual(lines.count, link == "Bluetooth" ? 16 : 17, link) }
                    if index == 1 { XCTAssertEqual(lines.count, start == 0 ? 0 : 5, "\(link), \(start)") }
                    for (line, click) in zip(lines, clicks) {
                        let place = "\(link), on \(start): \(name) \(click.id)"
                        XCTAssertEqual(try line.request.map { [try bytes($0.method, $0.params)] } ?? [], try click.asked.map { try bytes($0.method, $0.params) }, place)
                        XCTAssertEqual(line.request == nil, line.isTicked, "\(place): only what is there already asks for nothing")
                        compared[link, default: 0] += 1
                    }
                }
            }
        }
        print("requests of the menu and the page, the same:", compared)
        // From the game mode over Bluetooth there is no way for either, which is a state of the comparison above.
        XCTAssertEqual(compared, ["cable": 17 * 17 + 16 * 5, "receiver": 17 * 17 + 16 * 5, "Bluetooth": 16 * 16 + 15 * 5])
    }

    // MARK: Without the page

    /// The words the two share, letter for letter, and the effects with their names and order.
    func testTheWordsAndTheEffectsAreThoseOfThePage() async throws {
        let page = try await PageLayoutTests.open("vi", in: folder, script: Self.hurry)
        let table = try await page.run([String: [String: String]].self, "return HI75TEXT.TABLE")
        XCTAssertGreaterThan(table.count, 600, "control")
        for text in PageText.allCases {
            let theirs = try XCTUnwrap(table[text.rawValue], text.rawValue)
            XCTAssertEqual([text.text.vi, text.text.en], [theirs["vi"], theirs["en"]], text.rawValue)
        }
        struct Effect: Decodable { let id: Int; let vi: String; let en: String }
        let effects = try await page.run([Effect].self, "return HI75FX.EFFECTS.map((e) => ({ id: e.id, vi: HI75TEXT.TABLE[`effect.${e.id}`]?.vi ?? HI75FX.effectName?.(e.id) ?? '', en: '' }))")
        XCTAssertEqual(MenuFacts.effects.map(\.id), effects.map(\.id))
        XCTAssertEqual(Set(MenuFacts.effects.map(\.id)), Set(FirmwareEffects.fnCycle.map { Int($0) }), "and of the firmware")
    }

    private func wired(effect: Int = 8, calibration: Calibration? = Fixture.calibration()) -> MenuFacts {
        var facts = MenuFacts()
        facts.status = StatusReply(
            connection: .wired, dongle: false, model: "A3", osMode: 2, calibration: calibration.map(CalibrationReply.init), backups: 1, originalPalette: .saved, version: "")
        facts.state = StateReply(Fixture.real([10: UInt8(effect), 9: effect == 18 ? 1 : 0]).block, calibration: calibration, palette: nil)
        return facts
    }

    /// Found by walking the menu, not by a list: what can lead to a write is behind the two submenus, and
    /// is gone whenever anything stands in the way.
    func testEveryLineThatCanWrite() async throws {
        func writes(_ facts: MenuFacts) -> [[String]] { facts.entries.flatMap { $0.walk() }.filter { $0.entry.request != nil }.map(\.path) }
        let open = writes(wired())
        XCTAssertEqual(open.count, 16 + 4, "every effect and level but the current ones")
        XCTAssertEqual(Set(open.map { $0.dropLast().joined() }), [PageText.lightEffects.text.en, PageText.brightness.text.en])
        for (effect, _) in MenuFacts.effects { XCTAssertEqual(writes(wired(effect: effect)).count, 16 + (effect == 0 ? 0 : 4), "\(effect)") }
        XCTAssertEqual(MenuObstacle.allCases.count, 3, "each is below")
        let ways: [String: (inout MenuFacts) -> Void] = [
            "answers to come": { $0.isAsking = true }, "a write under way": { $0.obstacle = .writing }, "a page with something to send": { $0.obstacle = .pageBusy }, "the guide": { $0.obstacle = .setup }, "facts that are old": { $0.isOld = true }, "no status": { $0.status = nil },
            "a refusal": { $0.statusError = AppStrings.closing }, "no state": { $0.state = nil }, "a state that was not read": { $0.stateError = AppStrings.closing; $0.state = nil },
            "no keyboard": { $0.status = StatusReply(connection: .none, dongle: false, model: nil, osMode: nil, calibration: nil, backups: 0, originalPalette: .none, version: "") },
            "not calibrated": { [self] in $0 = wired(calibration: nil) },
        ]
        for (name, change) in ways {
            var facts = wired()
            change(&facts)
            XCTAssertEqual(writes(facts), [], name)
            let menus = facts.entries.filter { $0.children != nil }
            XCTAssertEqual(menus.map(\.isEnabled), [false, false], name)
            XCTAssertNotNil(reason(facts.entries), "\(name): it says why")
        }
        // On all three links, as the whole menu with its top level: these methods, in these two submenus.
        let page = try await PageLayoutTests.open("vi", in: folder, script: Self.hurry)
        _ = try await page.run([String].self, Self.tools)
        for (link, method, count) in [("cable", "setLighting", 16 + 4), ("receiver", "receiverLighting", 16 + 4), ("Bluetooth", "bluetoothLighting", 15 + 4)] {
            _ = try await page.run(Bool.self, "await T.go(T.states[state]); return true", ["state": link])
            let simulation = Simulation(), desk = MenuDesk(from: simulation, later: { _, _ in }) {}
            let lines = try await opened(desk, simulation, page.run(Facts.self, "return T.facts()"), link).flatMap { $0.walk() }.filter { $0.entry.request != nil }
            XCTAssertEqual(lines.count, count, link)
            XCTAssertEqual(Set(lines.compactMap(\.entry.request?.method)), [method])
            XCTAssertEqual(Set(lines.compactMap(\.entry.request).flatMap(\.params.keys)), ["effectId", "brightness"])
            XCTAssertEqual(Set(lines.map { $0.path.dropLast().joined() }), [PageText.lightEffects.text.en, PageText.brightness.text.en], "\(link): nowhere else")
        }
        // The way out is there in every state.
        for facts in [MenuFacts(), wired()] {
            XCTAssertEqual(facts.entries.flatMap { $0.walk() }.filter { [.openWindow, .quit].contains($0.entry.action) }.map(\.entry.isEnabled), [true, true])
        }
    }

    func testTheItemSaysOnlyThatTheBatteryIsLowOrAChangeFailed() throws {
        let readAt = Fixture.date
        func look(_ percent: Int, onPower: Bool = false, isSeen: Bool = true, hasFailed: Bool = false, after age: TimeInterval = 0) throws -> ItemLook {
            let json = """
                {"access":"granted","battery":{"percent":\(percent),"isOnUSBPower":\(onPower),"readAt":"\(readAt.ISO8601Format())","isOld":false},"bluetoothLighting":{"changes":[],"isOn":false,"isWritable":false,"known":null,"last":null,"state":"none"},"config":null,"isReading":false,"isSeen":\(isSeen),"isWritable":false,"isWriteOn":false,"lastRead":"answered","link":"bluetooth"}
                """
            return ItemLook(try JSONDecoder().decode(WirelessStateReply.self, from: Data(json.utf8)), hasFailed: hasFailed, now: readAt.addingTimeInterval(age))
        }
        for percent in 0...255 { XCTAssertEqual(try look(percent).text, percent <= 20 ? "\(percent)%" : "") }
        XCTAssertEqual([try look(5, onPower: true).text, try look(5, isSeen: false).text, ItemLook(.off, hasFailed: false, now: readAt).text], ["", "", ""])
        XCTAssertEqual(try [0, 1800, 3590, 3610, 7200, 86400 * 3].map { try look(18, after: $0).text }, ["18%", "18%", "18%", "", "", ""])
        XCTAssertEqual([try look(5).isWarning, try look(90, hasFailed: true).isWarning], [false, true])
    }

    // MARK: With the service behind it

    private func service(_ keyboard: MockKeyboard, wireless: WirelessMonitor? = nil, support: URL? = nil, devices: [USBDeviceID] = [.wired]) throws -> BridgeService {
        let url = support ?? folder.url
        try CalibrationStore(url: url.appendingPathComponent("calibration.json")).save(Fixture.calibration())
        return BridgeService(
            controller: Controller(openTransport: { keyboard }, listDevices: { devices }, supportDirectory: url, now: { Fixture.date }, sleep: { _ in }),
            access: .full, wireless: wireless, language: LanguageSetting(.vi, store: nil) { _ in }, setup: SetupSetting(SetupProgress(isComplete: true), store: nil),
            openSettings: {}, reopen: {})
    }
    private final class Later { var work: (@MainActor () -> Void)? }
    private let later = Later()
    private func desk(_ service: BridgeService) -> MenuDesk {
        let desk = MenuDesk(service: service, later: { [later] _, work in later.work = work }) {}
        service.observeWrites { news in DispatchQueue.main.async { MainActor.assumeIsolated { desk.hasHeard(news) } } }
        return desk
    }
    private func settle(_ desk: MenuDesk, _ service: BridgeService) async throws {
        for _ in 0..<1000 where desk.isAsking || service.isWriting { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(30)) // the news arrive
        XCTAssertFalse(desk.isAsking || service.isWriting)
    }
    private func line(_ desk: MenuDesk, _ menu: PageText, _ title: LocalizedText) throws -> LightingRequest {
        try XCTUnwrap(desk.entries.first { $0.title == menu.text }?.children?.first { $0.title == title }?.request)
    }

    private func requests(_ desk: MenuDesk) -> Int { desk.entries.flatMap { $0.walk() }.filter { $0.entry.request != nil }.count }
    private func open(_ desk: MenuDesk, _ service: BridgeService) async throws { desk.menuOpened(); try await settle(desk, service) }

    func testAChangeFromTheMenuAndOneThatFails() async throws {
        let keyboard = MockKeyboard(), service = try service(keyboard), desk = desk(service)
        XCTAssertEqual(requests(desk), 0, "nothing was asked yet")
        desk.menuOpened()
        XCTAssertTrue(desk.isAsking)
        XCTAssertEqual(requests(desk), 0, "it opens at once, and waits with this")
        try await settle(desk, service)
        let before = keyboard.config
        try desk.pick(line(desk, .lightEffects, PageText.effectRipples.text))
        XCTAssertTrue(service.isWriting)
        XCTAssertEqual(desk.entries.filter { $0.children != nil }.map(\.isEnabled), [false, false], "while it is written")
        desk.menuClosed()
        try await settle(desk, service)
        XCTAssertEqual(keyboard.writes.count, 1)
        XCTAssertEqual(zip(before, keyboard.config).enumerated().filter { $1.0 != $1.1 }.map(\.offset), [10])
        XCTAssertEqual(keyboard.config[10], 7)
        XCTAssertFalse(desk.look.isWarning, "a success says nothing")
        try await open(desk, service)
        XCTAssertEqual(desk.entries.first { $0.title == PageText.lightEffects.text }?.children?.filter(\.isTicked).map(\.title), [PageText.effectRipples.text], "the tick moves")

        // Refused by the keyboard: the first line says so when the menu is opened next, and until it closes.
        keyboard.ignoresWrites = true
        try desk.pick(line(desk, .lightEffects, PageText.effectStars.text))
        desk.menuClosed()
        try await settle(desk, service)
        XCTAssertTrue(desk.look.isWarning)
        let said = try XCTUnwrap(desk.entries.first?.title)
        XCTAssertTrue(said.vi.hasPrefix("Chưa lưu. ") && said.en.hasPrefix("Not saved. "), "\(said)")
        desk.menuClosed() // the same closing once more: nobody has seen it yet
        XCTAssertTrue(desk.look.isWarning)
        // Somebody else's success says nothing about it.
        keyboard.ignoresWrites = false
        service.accept(["method": "setLighting", "params": ["effectId": 5]], from: .page) { _ in }
        try await settle(desk, service)
        XCTAssertEqual(keyboard.config[10], 5, "control: it went well")
        XCTAssertEqual(desk.entries.first?.title, said, "still")
        try await open(desk, service)
        XCTAssertEqual(desk.entries.first?.title, said, "now it is seen")
        XCTAssertFalse(try XCTUnwrap(desk.entries.first).isEnabled)
        desk.menuClosed()
        XCTAssertFalse(desk.look.isWarning)
        XCTAssertEqual(desk.entries.first?.title, PageText.connectionWired.text)
        // Or until the next change from the menu goes well.
        try await open(desk, service)
        keyboard.ignoresWrites = true
        try desk.pick(line(desk, .lightEffects, PageText.effectStars.text))
        desk.menuClosed()
        try await settle(desk, service)
        XCTAssertTrue(desk.look.isWarning)
        keyboard.ignoresWrites = false
        try await open(desk, service)
        try desk.pick(line(desk, .lightEffects, PageText.effectStars.text))
        try await settle(desk, service)
        XCTAssertFalse(desk.look.isWarning)
    }

    /// What is chosen counts if it would be offered at this moment, not when the menu was drawn.
    func testAChoiceFromAnOldMenuIsRefusedAndSaid() async throws {
        let old = LightingRequest(method: Controller.lightingMethod, params: ["effectId": 5])
        let ways: [(String, (MenuDesk, BridgeService, MockKeyboard) -> Void)] = [
            ("never opened", { _, _, _ in }),
            ("still asking", { desk, _, _ in desk.menuOpened() }),
            ("the page is busy", { _, service, _ in service.accept(["method": "pageBusy", "params": ["isOn": true, "hasChoices": true]], from: .page) { _ in } }),
            ("the page writes", { _, service, _ in service.accept(["method": "setLighting", "params": ["effectId": 5]], from: .page) { _ in } }),
        ]
        for (name, change) in ways {
            let keyboard = MockKeyboard(), service = try service(keyboard), desk = desk(service)
            if name != "never opened" { try await open(desk, service) }
            change(desk, service, keyboard)
            let from = keyboard.config[10]
            desk.pick(old)
            XCTAssertTrue(desk.look.isWarning, name)
            try await settle(desk, service)
            XCTAssertTrue(desk.look.isWarning, name)
            XCTAssertEqual(keyboard.writes.count, name == "the page writes" ? 1 : 0, name)
            if name != "the page writes" { XCTAssertEqual(keyboard.config[10], from) }
        }
        // Another number for the same line: what the effect was when it was drawn.
        let keyboard = MockKeyboard(), service = try service(keyboard), desk = desk(service)
        try await open(desk, service)
        let drawn = try line(desk, .brightness, LocalizedText(verbatim: "1"))
        keyboard.config[10] = 5 // an Fn key
        desk.menuClosed()
        try await open(desk, service)
        desk.pick(drawn)
        try await settle(desk, service)
        XCTAssertEqual([keyboard.writes.count, Int(keyboard.config[10])], [0, 5])
        XCTAssertTrue(desk.look.isWarning)
        try desk.pick(line(desk, .brightness, LocalizedText(verbatim: "1")))
        try await settle(desk, service)
        XCTAssertEqual(keyboard.writes.count, 1, "control")
        // A refusal of the service itself is read, too: the reply says no, and no news ever comes of it.
        let closed = Simulation(), other = MenuDesk(from: closed, later: { _, _ in }) {}
        closed.facts = Facts(status: String(data: try JSONEncoder().encode(wired().status), encoding: .utf8), wireless: nil, state: String(data: try JSONEncoder().encode(wired().state), encoding: .utf8), obstacle: nil)
        other.menuOpened()
        for _ in 0..<500 where other.isAsking { try await Task.sleep(for: .milliseconds(2)) }
        try other.pick(line(other, .lightEffects, PageText.effectRipples.text))
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(closed.asked.last, "setLighting")
        XCTAssertTrue(other.look.isWarning)
        other.hasLostAChoice()
        XCTAssertEqual(other.entries.first?.title, AppStrings.choiceNotSent)
    }

    /// While it is open: the end of anybody's write, and half a minute, make it ask again.
    func testAnOpenMenuAsksAgain() async throws {
        let keyboard = MockKeyboard(), service = try service(keyboard), desk = desk(service)
        try await open(desk, service)
        XCTAssertGreaterThan(requests(desk), 0)
        service.accept(["method": "setLighting", "params": ["effectId": 5]], from: .page) { _ in }
        try await settle(desk, service)
        XCTAssertEqual(desk.entries.first { $0.title == PageText.lightEffects.text }?.children?.filter(\.isTicked).map(\.title), [PageText.effectRaindrops.text])
        desk.menuClosed()
        service.accept(["method": "setLighting", "params": ["effectId": 5]], from: .page) { _ in }
        try await settle(desk, service)
        XCTAssertFalse(desk.isAsking)
    }

    /// On each link: after half a minute nothing can be chosen, one line says why, and nothing was asked for.
    /// The same clock holds for a choice that comes from somewhere else later on.
    func testAnOpenMenuGrowsOld() async throws {
        let page = try await PageLayoutTests.open("vi", in: folder, script: Self.hurry)
        _ = try await page.run([String].self, Self.tools)
        for link in ["cable", "receiver", "Bluetooth"] {
            _ = try await page.run(Bool.self, "await T.go(T.states[state]); return true", ["state": link])
            let simulation = Simulation(), start: TimeInterval = 500
            var time = start, waiting: [(at: TimeInterval, work: @MainActor () -> Void)] = [], drawn = 0
            let desk = MenuDesk(from: simulation, later: { seconds, work in waiting.append((time + seconds, work)) }, uptime: { time }) { drawn += 1 }
            func go(to end: TimeInterval) {
                while let next = waiting.indices.min(by: { waiting[$0].at < waiting[$1].at }), waiting[next].at <= end {
                    let (at, work) = waiting.remove(at: next)
                    (time, simulation.age) = (at, at - start)
                    work()
                }
                (time, simulation.age) = (end, end - start)
            }
            let entries = try await opened(desk, simulation, page.run(Facts.self, "return T.facts()"), link)
            let request = try XCTUnwrap(entries.flatMap { $0.walk() }.compactMap(\.entry.request).first)
            let asked = simulation.asked
            go(to: start + 29)
            XCTAssertGreaterThan(requests(desk), 0, link)
            let before = drawn
            go(to: start + 30)
            XCTAssertEqual(drawn, before + 1, "\(link): it is drawn once more")
            XCTAssertEqual([requests(desk), reason(desk.entries) == .old ? 1 : 0], [0, 1], link)
            go(to: start + 600)
            XCTAssertEqual([waiting.count, drawn], [0, before + 1], "\(link): and then nothing any more")
            desk.pick(request)
            desk.menuClosed()
            desk.pick(request)
            XCTAssertEqual(simulation.asked, asked, "\(link): nothing was asked for, and nothing sent")
            XCTAssertTrue(desk.look.isWarning)
            simulation.age = 0
            desk.menuOpened()
            for _ in 0..<500 where desk.isAsking { try await Task.sleep(for: .milliseconds(2)) }
            XCTAssertGreaterThan(requests(desk), 0, "\(link): the next opening")
            desk.pick(request)
            XCTAssertEqual(simulation.asked.last, request.method, "control: now it is sent")
        }
    }

    /// Without the cable nothing can be chosen on settings that were not read for this opening.
    func testNothingIsChosenOnWhatWasReadBefore() async throws {
        let page = try await PageLayoutTests.open("vi", in: folder, script: Self.hurry)
        _ = try await page.run([String].self, Self.tools)
        for link in ["receiver", "Bluetooth"] {
            _ = try await page.run(Bool.self, "await T.go(T.states[state]); return true", ["state": link])
            let facts = try await page.run(Facts.self, "return T.facts()")
            for isFresh in [true, false] {
                let simulation = Simulation(), desk = MenuDesk(from: simulation, later: { _, _ in }) {}
                simulation.isFresh = isFresh
                let entries = try await opened(desk, simulation, facts)
                XCTAssertEqual(entries.flatMap { $0.walk() }.contains { $0.entry.request != nil }, isFresh, link)
                XCTAssertEqual(reason(entries), isFresh ? nil : .noAnswer, link)
            }
        }
    }

    /// What the page asked for and nobody can see the end of there: the menu tells it.
    func testAWriteOfThePageThatFailsWithoutAWindow() async throws {
        for hasWindow in [true, false] {
            let keyboard = MockKeyboard(), service = try service(keyboard), desk = desk(service)
            desk.hasWindow = hasWindow
            keyboard.ignoresWrites = true
            service.accept(["method": "setLighting", "params": ["effectId": 7]], from: .page) { _ in }
            try await settle(desk, service)
            XCTAssertEqual(desk.look.isWarning, !hasWindow)
        }
    }

    /// Over Bluetooth: the same consent, the same journal and the same way as for the page.
    func testAChangeOverBluetooth() async throws {
        let bench = try BluetoothBench(isLightingOn: true)
        try bench.gather()
        bench.pass(20)
        let service = try service(MockKeyboard(), wireless: bench.monitor, support: bench.folder.url, devices: []), desk = desk(service)
        desk.menuOpened()
        try await settle(desk, service)
        let journal = try bench.journal().count
        try desk.pick(line(desk, .lightEffects, PageText.effectRipples.text))
        try await settle(desk, service)
        XCTAssertGreaterThan(try bench.journal().count, journal)
        XCTAssertEqual(bench.lighting.last?.outcome.isDone, true)
        XCTAssertFalse(desk.look.isWarning)
        // The consent is taken back: nothing can be chosen, and what was drawn before is refused and said.
        let old = LightingRequest(method: "bluetoothLighting", params: ["effectId": 5])
        try bench.monitor.setBluetoothLighting(false)
        XCTAssertEqual(desk.entries.flatMap { $0.walk() }.filter { $0.entry.request != nil }.count, 0)
        XCTAssertTrue(desk.entries.contains { $0.title == MenuReason.bluetoothOff.text })
        let written = bench.world.writes.count
        desk.pick(old)
        try await settle(desk, service)
        XCTAssertEqual(bench.world.writes.count, written)
        XCTAssertTrue(desk.look.isWarning)
    }

    // MARK: To look at

    func testPrintTheMenu() async throws {
        let page = try await PageLayoutTests.open("vi", in: folder, script: Self.hurry)
        _ = try await page.run([String].self, Self.tools)
        let simulation = Simulation()
        var looks: [(String, [MenuEntry])] = [("just opened", MenuFacts().entries)]
        for state in ["cable", "Bluetooth", "receiver", "Bluetooth, not allowed", "Bluetooth, no permission", "Bluetooth, held", "cable, not calibrated", "nothing"] {
            _ = try await page.run(Bool.self, "await T.go(T.states[state]); return true", ["state": state])
            let desk = MenuDesk(from: simulation, later: { _, _ in }) {}
            looks.append((state, try await opened(desk, simulation, page.run(Facts.self, "return T.facts()"))))
        }
        var failed = wired()
        failed.failure = PageText.notSaved.text(["reason": PageText.writing.text])
        looks.append(("cable, the last change failed", failed.entries))
        var writing = wired()
        writing.obstacle = .writing
        looks.append(("cable, writing", writing.entries))
        for language in Language.allCases {
            for (name, entries) in looks {
                let lines = entries.flatMap { $0.lines(language) }
                print("\n── \(language.rawValue): \(name)\n" + lines.joined(separator: "\n"))
                XCTAssertGreaterThanOrEqual(lines.count, 7)
                for (_, entry) in entries.flatMap({ $0.walk() }) {
                    guard let title = entry.title else { continue }
                    XCTAssertFalse(title[language].isEmpty || title[language].contains("{"), title.en)
                    for line in MenuEntry.lines(of: title[language]) { XCTAssertLessThanOrEqual(line.count, 58, line) }
                    XCTAssertEqual(MenuEntry.lines(of: title[language]).joined(separator: " "), title[language])
                }
            }
        }
    }

    // MARK: The window lets go

    /// A web view that nobody holds is gone, and its process with it; one that is held keeps it. WebKit
    /// says which process it is only in private, so this looks at the view alone.
    func testAWebViewThatIsLetGoIsGone() async throws {
        weak var web: WKWebView?
        do {
            let page = try await PageLayoutTests.open("en", in: folder)
            web = page.web
            XCTAssertNotNil(web, "control")
            let content = page.web.configuration.userContentController
            content.removeAllScriptMessageHandlers()
            content.removeAllUserScripts()
            page.web.stopLoading()
        }
        for _ in 0..<100 where web != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(web)
    }
}
