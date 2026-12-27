import Foundation
import Hi75Core

/// The language the app is showing now, and the way to change it.
///
/// The page shows a new language by itself and then reports it here, for the menus and for the next
/// launch. The page gets its first language from its address, see `AppOrigin.start(in:)`.
public final class LanguageSetting: Sendable {
    private let store: PreferencesStore?
    private let onChange: @Sendable (Language) -> Void
    private let lock = NSLock()
    /// Touched only under `lock`.
    nonisolated(unsafe) private var language: Language

    /// Without a store the choice lasts until the app quits; checks use that. `onChange` may be
    /// called on any thread.
    public init(_ language: Language, store: PreferencesStore?, onChange: @escaping @Sendable (Language) -> Void) {
        self.language = language
        self.store = store
        self.onChange = onChange
    }

    public var current: Language { lock.withLock { language } }

    /// Takes effect even when it cannot be saved, which throws.
    func choose(_ language: Language) throws {
        lock.withLock { self.language = language }
        onChange(language)
        try store?.update { $0.language = language }
    }
}
