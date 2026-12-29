import AppKit
import Hi75AppSupport
import Hi75Core

/// The item in the menu bar and its menu. What is in it is decided in `MenuDesk`; here it is drawn.
@MainActor
final class MenuBarItem: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let language: LanguageSetting
    private var desk: MenuDesk!
    private let openWindow: () -> Void
    private var look: ItemLook?
    private var isOpen = false

    init(service: BridgeService, language: LanguageSetting, openWindow: @escaping () -> Void) {
        self.language = language
        self.openWindow = openWindow
        super.init()
        desk = MenuDesk(
            // The main queue goes on while a menu is open.
            service: service, later: { seconds, work in DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { work() } },
            onChange: { [weak self] in self?.update() })
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        update()
    }

    /// The item goes at once, and a menu that is open with it.
    func takeAway() {
        isOpen = false
        desk.menuClosed()
        NSStatusBar.system.removeStatusItem(item)
    }

    var hasWindow: Bool {
        get { desk.hasWindow }
        set { desk.hasWindow = newValue }
    }

    func hasHeard(_ news: WriteNews) { desk.hasHeard(news) }
    func hasLostAChoice() { desk.hasLostAChoice() }

    /// Costs next to nothing when all is as it was. The menu is made anew only while it is open.
    func update() {
        if desk.look != look { draw(desk.look) }
        if isOpen { fill(menu, with: desk.entries) }
    }

    private func draw(_ look: ItemLook) {
        self.look = look
        item.button?.image = Self.glyph(isWarning: look.isWarning)
        item.button?.title = look.text
        item.button?.imagePosition = look.text.isEmpty ? .imageOnly : .imageLeading
        item.button?.setAccessibilityLabel(AppDelegate.appName)
    }

    // MARK: The glyph

    private static func glyph(isWarning: Bool) -> NSImage {
        let keyboard = NSImage(systemSymbolName: "keyboard", accessibilityDescription: AppDelegate.appName) ?? drawnKeyboard()
        guard isWarning else {
            keyboard.isTemplate = true
            return keyboard
        }
        let mark = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
        let gap: CGFloat = 2
        let markSize = mark?.size ?? NSSize(width: 6, height: 14)
        let size = NSSize(width: keyboard.size.width + gap + markSize.width, height: max(keyboard.size.height, markSize.height))
        let both = NSImage(size: size, flipped: false) { _ in
            keyboard.draw(at: NSPoint(x: 0, y: (size.height - keyboard.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
            let corner = NSPoint(x: keyboard.size.width + gap, y: (size.height - markSize.height) / 2)
            if let mark { mark.draw(at: corner, from: .zero, operation: .sourceOver, fraction: 1) } else {
                ("!" as NSString).draw(at: corner, withAttributes: [.font: NSFont.boldSystemFont(ofSize: 12)])
            }
            return true
        }
        both.isTemplate = true
        return both
    }

    /// For a macOS without the symbol: a frame, two rows of keys and the space bar.
    private static func drawnKeyboard() -> NSImage {
        NSImage(size: NSSize(width: 20, height: 14), flipped: false) { rect in
            NSColor.black.set()
            let frame = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 2, yRadius: 2)
            frame.lineWidth = 1.2
            frame.stroke()
            for row in 0..<2 { for key in 0..<5 { NSRect(x: 4 + 2.6 * CGFloat(key), y: 6 + 2.6 * CGFloat(row), width: 1.4, height: 1.4).fill() } }
            NSRect(x: 6, y: 3.4, width: 8, height: 1.4).fill()
            return true
        }
    }

    // MARK: The menu

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu, with: desk.entries) }

    func menuWillOpen(_ menu: NSMenu) {
        isOpen = true
        desk.menuOpened()
    }

    func menuDidClose(_ menu: NSMenu) {
        isOpen = false
        desk.menuClosed()
    }

    /// In place, so that a menu that is open stays as it is but for what has changed.
    private func fill(_ menu: NSMenu, with entries: [MenuEntry]) {
        var old = menu.items
        let items = entries.map { entry in
            let place = old.firstIndex { $0.isSeparatorItem == (entry.title == nil) && ($0.submenu == nil) == (entry.children == nil) }
            let item = place.map { old.remove(at: $0) } ?? (entry.title == nil ? NSMenuItem.separator() : NSMenuItem())
            set(item, to: entry)
            return item
        }
        if items != menu.items { menu.items = items }
    }

    private func set(_ item: NSMenuItem, to entry: MenuEntry) {
        guard let title = entry.title?[language.current] else { return }
        let lines = MenuEntry.lines(of: title)
        item.title = title
        // Only this way a title has more than one line.
        item.attributedTitle = lines.count == 1 ? nil : NSAttributedString(
            string: lines.joined(separator: "\n"), attributes: [.font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize)])
        item.isEnabled = entry.isEnabled
        item.state = entry.isTicked ? .on : .off
        item.representedObject = entry.action
        item.target = self
        item.action = entry.isEnabled && entry.children == nil ? #selector(choose(_:)) : nil
        item.keyEquivalent = entry.action == .quit ? "q" : ""
        guard let children = entry.children else { return }
        if item.submenu == nil { item.submenu = NSMenu() }
        item.submenu?.autoenablesItems = false
        if let submenu = item.submenu { fill(submenu, with: children) }
    }

    @objc private func choose(_ item: NSMenuItem) {
        switch item.representedObject as? MenuEntry.Action {
        case .change(let request): desk.pick(request)
        case .openWindow: openWindow()
        case .quit: NSApp.terminate(nil)
        case .some(.none), nil: break
        }
    }
}
