import Foundation
import Hi75Core

/// Whether macOS opens the app at login, as macOS tells it.
public enum LoginItemStatus: String, Codable, CaseIterable, Sendable {
    case on, off
    /// Registered, and not opened: it is switched off in System Settings, or was never switched on there.
    case needsApproval = "needs_approval"
    /// macOS knows of no such app. That is also what an app reads that was never registered.
    case notFound = "not_found"
    /// Nobody to ask, as in a check.
    case unavailable
}

/// What macOS answers when it does not do it. Anything else is passed on as it is.
public enum LoginItemProblem: Error, CaseIterable, Sendable {
    case alreadyRegistered, deniedByUser, invalidSignature
    /// There is nothing to take off the list.
    case notRegistered
}

/// The way to macOS. The app has the one that does something; see `SystemLoginItem`.
public protocol LoginItem: Sendable {
    /// Not even this is asked without need: there is a report that macOS then takes the copy of the app
    /// that asks for the one to open. So it is asked when the page's section comes into view, when the app
    /// is used again while it is, and when a switch is used.
    func status() -> LoginItemStatus
    /// Only ever after a click, and never to put right what macOS says: it may be the user who took the
    /// app off the list.
    func register() throws
    func unregister() throws
}

/// What the page gets for the App section.
public struct AppStateReply: Codable, Equatable, Sendable {
    public let keepInMenuBar: Bool
    public let openAtLogin: LoginItemStatus
    /// The user switched it on here. macOS, or the user in System Settings, may have made another thing of it.
    public let isOpenAtLoginWanted: Bool
}

/// The two choices about the app itself: an item in the menu bar, without which nothing changes, and
/// opening at login, which is there only with it.
public final class MenuBarSetting: Sendable {
    private let store: PreferencesStore?
    private let loginItem: LoginItem?
    private let onChange: @Sendable (Bool) -> Void
    /// One change at a time, with what macOS is asked in it.
    private let changes = NSLock()
    private let lock = NSLock()
    /// Touched only under `lock`.
    nonisolated(unsafe) private var isKept: Bool
    nonisolated(unsafe) private var isLoginWanted: Bool

    /// Without a store nothing can be switched on; checks use that. `onChange` may be called on any thread.
    public init(store: PreferencesStore?, loginItem: LoginItem?, onChange: @escaping @Sendable (Bool) -> Void = { _ in }) {
        self.store = store
        self.loginItem = loginItem
        self.onChange = onChange
        let preferences = store?.load() ?? Preferences()
        isKept = preferences.keepInMenuBar
        isLoginWanted = preferences.openAtLogin
    }

    public var keepsInMenuBar: Bool { lock.withLock { isKept } }

    /// macOS is asked whatever the file says: it may still open the app after the preferences were deleted,
    /// or when it could not be taken off the list.
    func state() -> AppStateReply {
        let (isKept, isWanted) = lock.withLock { (self.isKept, isLoginWanted) }
        return AppStateReply(keepInMenuBar: isKept, openAtLogin: loginItem?.status() ?? .unavailable, isOpenAtLoginWanted: isWanted)
    }

    /// Switching off always takes effect, and takes the opening at login with it. Switching on takes effect
    /// only once it is saved.
    func setKeepInMenuBar(_ isOn: Bool) throws {
        try changes.withLock {
            guard !isOn else {
                guard let store else { throw BridgeFailure.readOnly }
                try store.update { $0.keepInMenuBar = true }
                lock.withLock { isKept = true }
                return onChange(true)
            }
            lock.withLock { isKept = false }
            onChange(false)
            // Both are tried, whatever becomes of the first.
            let left = Result { try leaveLogin() }
            try store?.update { ($0.keepInMenuBar, $0.openAtLogin) = (false, false) }
            try left.get()
        }
    }

    func setOpenAtLogin(_ isOn: Bool) throws {
        try changes.withLock {
            guard let loginItem, let store else { throw BridgeFailure.readOnly }
            guard isOn else {
                let left = Result { try leaveLogin() }
                try store.update { $0.openAtLogin = false }
                return try left.get()
            }
            guard keepsInMenuBar else { throw BridgeFailure(code: "login_needs_menu_bar", message: AppStrings.loginNeedsMenuBar) }
            try store.update { $0.openAtLogin = true }
            var problem: Error?
            do { if loginItem.status() != .on { try loginItem.register() } } catch { problem = error }
            // It may be on the list all the same, or wait there for the user, and the page says so. And it
            // may not be, although macOS had nothing to say against it.
            let status = loginItem.status()
            let isOnTheList = [.on, .needsApproval].contains(status)
            lock.withLock { isLoginWanted = isOnTheList }
            guard !isOnTheList else { return }
            try? store.update { $0.openAtLogin = false }
            throw BridgeFailure(code: "login_refused", message: AppStrings.loginRefused(problem.map(Self.words) ?? AppStrings.loginNotTaken(status)))
        }
    }

    private func leaveLogin() throws {
        lock.withLock { isLoginWanted = false }
        guard let loginItem, [.on, .needsApproval].contains(loginItem.status()) else { return }
        do { try loginItem.unregister() } catch LoginItemProblem.notRegistered {} catch {
            throw BridgeFailure(code: "login_not_left", message: AppStrings.loginNotLeft(Self.words(error)))
        }
    }

    private static func words(_ error: Error) -> LocalizedText {
        switch error as? LoginItemProblem {
        case .alreadyRegistered: AppStrings.loginAlreadyRegistered
        case .deniedByUser: AppStrings.loginDenied
        case .invalidSignature: AppStrings.loginSignature
        case .notRegistered: AppStrings.loginNotRegistered
        case nil: LocalizedText(describing: error)
        }
    }
}
