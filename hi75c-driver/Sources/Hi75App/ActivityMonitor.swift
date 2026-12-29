import AppKit
import Hi75AppSupport

/// Watches the window and the display, and reports when the page should pause.
@MainActor
final class ActivityMonitor: NSObject {
    private let window: NSWindow
    private let onChange: (Bool) -> Void
    private var activity = PageActivity()
    private var isPaused: Bool?

    init(window: NSWindow, onChange: @escaping (Bool) -> Void) {
        self.window = window
        self.onChange = onChange
        super.init()
        let windowEvents = [
            NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
        ]
        for name in windowEvents {
            NotificationCenter.default.addObserver(self, selector: #selector(update), name: name, object: window)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screensSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screensWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        activity.areScreensAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    /// The window is gone for good.
    func stop() {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    /// Reports the current state again, for a page that has just loaded.
    func report() {
        isPaused = nil
        update()
    }

    @objc private func screensSlept() {
        activity.areScreensAsleep = true
        update()
    }

    @objc private func screensWoke() {
        activity.areScreensAsleep = false
        update()
    }

    @objc private func update() {
        activity.isWindowVisible = window.occlusionState.contains(.visible)
        activity.isWindowMinimized = window.isMiniaturized
        let shouldPause = activity.shouldPause
        guard shouldPause != isPaused else { return }
        isPaused = shouldPause
        onChange(shouldPause)
    }
}
