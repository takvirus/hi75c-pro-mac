import Foundation

/// The languages of the app, the page and the command line. The raw values are what
/// `preferences.json` and the page use; never rename one.
public enum Language: String, CaseIterable, Codable, Sendable {
    case vi, en

    /// For someone who has not chosen: Vietnamese when that is the first language of the Mac.
    /// `preferred` is a list such as `Locale.preferredLanguages`.
    public init(preferred: [String]) {
        let first = preferred.first?.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
        self = first == "vi" ? .vi : .en
    }

    /// An override for one run, then the saved choice, then the language of the Mac. The preferences
    /// are not even read when there is an override.
    public static func resolve(
        override: String? = nil, preferences: @autoclosure () -> Preferences, preferred: [String] = Locale.preferredLanguages
    ) -> Language {
        if let override, let language = Language(rawValue: override) { return language }
        return preferences().language ?? Language(preferred: preferred)
    }

    /// Names the variable that overrides the language of one run of `hi75ctl`: `HI75C_LANG=en`.
    public static let environmentKey = "HI75C_LANG"
}

/// One text in every language. There is no way to give it in one language only, so a string that is
/// missing its translation does not compile.
///
/// Texts travel as this type and become a `String` where they are shown. An error made before the
/// user switched can therefore still be shown in the new language.
///
/// Written only in the string tables: `Strings*.swift` here and `AppStrings.swift` in Hi75AppSupport.
/// `LocalizationTests` goes red for one made anywhere else.
public struct LocalizedText: Codable, Equatable, Hashable, Sendable {
    public let vi: String
    public let en: String

    public init(vi: String, en: String) {
        self.vi = vi
        self.en = en
    }

    /// For what is no language: names, codes, paths, and texts stored by the user. Never a literal.
    public init(verbatim text: String) { self.init(vi: text, en: text) }

    /// Put together from texts, or by the rules of a language. Never a literal.
    public init(in language: (Language) -> String) { self.init(vi: language(.vi), en: language(.en)) }

    /// What to tell the user about an error, whatever its type.
    ///
    /// The text macOS has for its own errors comes in the language of the Mac and cannot be asked for
    /// in another, so the common ones are said in our own words and the rest by their number.
    public init(describing error: Error) {
        if let error = error as? Hi75Error {
            self = error.text
            return
        }
        let system = error as NSError
        let name = LocalizedText(verbatim: (system.userInfo[NSFilePathErrorKey] as? String) ?? "")
        let reason: LocalizedText
        switch (system.domain, system.code) {
        case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError): reason = Strings.diskFull
        case (NSCocoaErrorDomain, NSFileWriteNoPermissionError), (NSCocoaErrorDomain, NSFileReadNoPermissionError):
            reason = Strings.fileNotAllowed
        case (NSCocoaErrorDomain, NSFileWriteVolumeReadOnlyError): reason = Strings.volumeReadOnly
        case (NSCocoaErrorDomain, NSFileWriteFileExistsError): reason = Strings.fileExists
        case (NSCocoaErrorDomain, NSFileNoSuchFileError), (NSCocoaErrorDomain, NSFileReadNoSuchFileError):
            reason = Strings.fileMissing
        default: reason = Strings.systemError(domain: system.domain, code: system.code)
        }
        self = name.vi.isEmpty ? reason : .joined([name, reason], separator: ": ")
    }

    public subscript(language: Language) -> String {
        switch language {
        case .vi: return vi
        case .en: return en
        }
    }

    public static func joined(_ parts: [LocalizedText], separator: String = " ") -> LocalizedText {
        LocalizedText(
            vi: parts.map(\.vi).joined(separator: separator), en: parts.map(\.en).joined(separator: separator))
    }
}
