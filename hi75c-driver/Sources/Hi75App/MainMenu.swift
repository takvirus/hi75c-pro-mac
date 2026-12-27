import AppKit
import Hi75AppSupport
import Hi75Core

@MainActor
enum MainMenu {
    static func make(appName: String, in language: Language) -> NSMenu {
        let bar = NSMenu()
        add(to: bar, title: appName, [
            item(.about, #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item(.setup, #selector(AppDelegate.openSetup(_:))),
            .separator(),
            item(.hide, #selector(NSApplication.hide(_:)), "h"),
            item(.hideOthers, #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item(.showAll, #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item(.quit, #selector(NSApplication.terminate(_:)), "q"),
        ])
        add(to: bar, .edit, [
            item(.undo, Selector(("undo:")), "z"),
            item(.redo, Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item(.cut, #selector(NSText.cut(_:)), "x"),
            item(.copy, #selector(NSText.copy(_:)), "c"),
            item(.paste, #selector(NSText.paste(_:)), "v"),
            item(.selectAll, #selector(NSText.selectAll(_:)), "a"),
        ])
        NSApp.windowsMenu = add(to: bar, .window, [
            item(.minimize, #selector(NSWindow.performMiniaturize(_:)), "m"),
            item(.zoom, #selector(NSWindow.performZoom(_:))),
            .separator(),
            item(.close, #selector(NSWindow.performClose(_:)), "w"),
        ])
        setTitles(in: bar, language)
        return bar
    }

    /// Changes the titles in place. The items macOS adds to these menus by itself stay in the
    /// language the app was started in.
    static func show(_ language: Language) {
        if let bar = NSApp.mainMenu { setTitles(in: bar, language) }
    }

    private static func setTitles(in menu: NSMenu, _ language: Language) {
        for item in menu.items {
            if let title = item.representedObject as? MenuText {
                item.title = title.text[language]
                item.submenu?.title = item.title
            }
            if let submenu = item.submenu { setTitles(in: submenu, language) }
        }
    }

    /// Without a target an item goes to whatever has the focus, which is how the web view gets
    /// the Edit commands. The title is filled in by `setTitles`.
    private static func item(
        _ title: MenuText, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.representedObject = title
        return item
    }

    @discardableResult
    private static func add(to bar: NSMenu, _ text: MenuText? = nil, title: String = "", _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.items = items
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.representedObject = text
        holder.submenu = menu
        bar.addItem(holder)
        return menu
    }
}
