/// Whether somebody can see the item in the menu bar. If not, nothing is looked at for it.
public struct ItemActivity: Equatable, Sendable {
    public var hasItem = false
    public var areScreensAsleep = false
    /// Another user has the display.
    public var isSessionAway = false

    public init() {}

    public var isSeen: Bool { hasItem && !areScreensAsleep && !isSessionAway }
}

/// Where the app is to be seen, and what the end of its window means. Without the item in the menu bar
/// everything is as it is for any app with one window.
public struct AppPresence: Equatable, Sendable {
    public var keepsInMenuBar: Bool
    public var hasWindow: Bool

    public init(keepsInMenuBar: Bool, hasWindow: Bool) {
        self.keepsInMenuBar = keepsInMenuBar
        self.hasWindow = hasWindow
    }

    public var hasItem: Bool { keepsInMenuBar }
    public var isInDock: Bool { hasWindow || !keepsInMenuBar }
    public var quitsWithLastWindow: Bool { !keepsInMenuBar }

    /// `isLoginStart`: macOS opened the app at login, and nobody asked for a window.
    public func opensWindowAtStart(isLoginStart: Bool) -> Bool { !(keepsInMenuBar && isLoginStart) }
}
