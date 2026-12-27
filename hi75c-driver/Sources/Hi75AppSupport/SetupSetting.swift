import Foundation
import Hi75Core

/// How far the user is with the setup guide, and the way to remember it.
///
/// The page shows the guide and reports each step here. It learns where to start from its address,
/// see `AppOrigin.start(in:setup:)`, so that quitting halfway loses nothing.
public final class SetupSetting: Sendable {
    private let store: PreferencesStore?
    private let lock = NSLock()
    /// Touched only under `lock`.
    nonisolated(unsafe) private var progress: SetupProgress

    /// Without a store the progress lasts until the app quits; checks use that.
    public init(_ progress: SetupProgress, store: PreferencesStore?) {
        self.progress = progress
        self.store = store
    }

    public var current: SetupProgress { lock.withLock { progress } }

    /// Takes effect even when it cannot be saved, which throws.
    func save(_ progress: SetupProgress) throws {
        lock.withLock { self.progress = progress }
        try store?.update { $0.setup = progress }
    }
}
