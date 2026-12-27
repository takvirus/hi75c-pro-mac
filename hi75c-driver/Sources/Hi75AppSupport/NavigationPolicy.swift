import Foundation

/// Where a navigation may go. The web view only ever shows the bundled pages.
public enum NavigationPolicy: Equatable, Sendable {
    case allow
    case openInBrowser
    case refuse

    /// `replacesPage`: the navigation is for the main frame or asks for a new window.
    public static func decide(_ url: URL?, replacesPage: Bool, isLink: Bool) -> NavigationPolicy {
        guard let url else { return .refuse }
        if AppOrigin.contains(url) { return .allow }
        // Only web addresses leave the app: handing `file:` or another app's scheme to the
        // system would let a page open things on this Mac.
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { return .refuse }
        return replacesPage || isLink ? .openInBrowser : .refuse
    }
}
