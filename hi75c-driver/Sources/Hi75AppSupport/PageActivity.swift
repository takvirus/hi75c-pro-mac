/// Decides when the page should stop polling. Each poll is USB traffic, so it stops when nobody
/// can see the page. A window in view behind another app still counts as seen: the page has to
/// follow what is pressed on the keyboard meanwhile.
public struct PageActivity: Equatable, Sendable {
    public var isWindowVisible = true
    public var isWindowMinimized = false
    public var areScreensAsleep = false

    public init() {}

    public var shouldPause: Bool { !isWindowVisible || isWindowMinimized || areScreensAsleep }
}
