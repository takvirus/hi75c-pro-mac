import Foundation
import Hi75Core

public struct LaunchOptions: Equatable, Sendable {
    /// What a check can open: a tab, or the backups, which are a section of the Keyboard tab.
    public enum Tab: String, CaseIterable, Sendable { case keyboard, shortcuts, backups, lab }

    public struct Smoke: Equatable, Sendable {
        public var outputDirectory: URL
        public var tab: Tab?
        /// Opens the setup guide at this step.
        public var setupStep: SetupStep?
        /// The language to start in; nil is the same as for the user.
        public var language: Language?
        /// In the smallest window there can be.
        public var isSmall = false
        /// Also measures whether the page stops polling while the window cannot be seen.
        public var measuresVisibility = false
    }

    /// `--hid-probe`: looks at how the keyboard appears over Bluetooth, writes a report, exits.
    public struct HIDProbe: Equatable, Sendable {
        public static let allowedSeconds = 1...120

        public var outputDirectory: URL
        public var listenSeconds = 10
        public var request: WirelessRead?
    }

    public struct Invalid: Error, Equatable {
        public let message: LocalizedText
    }

    public var isDeveloper = false
    public var smoke: Smoke?
    public var hidProbe: HIDProbe?
    /// A run that ends by itself: no Dock icon, and it does not take the focus.
    public var isUnattended: Bool { smoke != nil || hidProbe != nil }

    /// Unknown `--` options are refused: a mistyped `--smoke` must not open the real app.
    /// Single-dash options (`-AppleLanguages …`) belong to Cocoa and are skipped.
    public init(arguments: [String]) throws(Invalid) {
        var outputDirectory: URL?
        var tab: Tab?
        var setupStep: SetupStep?
        var isSmall = false
        var language: Language?
        var measuresVisibility = false
        var probeDirectory: URL?
        var listenSeconds: Int?
        var request: WirelessRead?
        var rest = arguments[...]

        func value(of option: String) throws(Invalid) -> String {
            guard let next = rest.popFirst(), !next.isEmpty, !next.hasPrefix("-") else {
                throw Invalid(message: AppStrings.missingValue(after: option))
            }
            return next
        }
        while let argument = rest.popFirst() {
            switch argument {
            case "--dev": isDeveloper = true
            case "--smoke": outputDirectory = URL(fileURLWithPath: try value(of: argument), isDirectory: true)
            case "--smoke-visibility": measuresVisibility = true
            case "--smoke-tab":
                let name = try value(of: argument)
                tab = Tab(rawValue: name)
                if tab == nil { throw Invalid(message: AppStrings.noTab(name)) }
            case "--smoke-setup":
                let name = try value(of: argument)
                setupStep = SetupStep(rawValue: name)
                if setupStep == nil { throw Invalid(message: AppStrings.noSetupStep(name)) }
            case "--smoke-small": isSmall = true
            case "--smoke-language":
                let name = try value(of: argument)
                language = Language(rawValue: name)
                if language == nil { throw Invalid(message: AppStrings.noLanguage(name)) }
            case "--hid-probe": probeDirectory = URL(fileURLWithPath: try value(of: argument), isDirectory: true)
            case "--listen-seconds":
                let text = try value(of: argument)
                listenSeconds = Int(text).flatMap { HIDProbe.allowedSeconds.contains($0) ? $0 : nil }
                if listenSeconds == nil { throw Invalid(message: AppStrings.listenSecondsRange) }
            case "--request":
                let name = try value(of: argument)
                request = WirelessRead(name: name)
                if request == nil { throw Invalid(message: AppStrings.requestValues) }
            case _ where argument.hasPrefix("-") && !argument.hasPrefix("--"):
                if let next = rest.first, !next.hasPrefix("-") { rest.removeFirst() }
            default: throw Invalid(message: AppStrings.unknownArgument(argument))
            }
        }
        if let outputDirectory {
            guard tab == nil || setupStep == nil else { throw Invalid(message: AppStrings.tabOrSetup) }
            smoke = Smoke(
                outputDirectory: outputDirectory, tab: tab, setupStep: setupStep, language: language, isSmall: isSmall,
                measuresVisibility: measuresVisibility)
        } else if tab != nil || setupStep != nil || language != nil || isSmall || measuresVisibility {
            throw Invalid(message: AppStrings.smokeOptionsAlone)
        }
        if let probeDirectory {
            guard smoke == nil else { throw Invalid(message: AppStrings.probeWithSmoke) }
            var probe = HIDProbe(outputDirectory: probeDirectory, request: request)
            if let listenSeconds { probe.listenSeconds = listenSeconds }
            hidProbe = probe
        } else if listenSeconds != nil || request != nil {
            throw Invalid(message: AppStrings.probeOptionsAlone)
        }
    }
}
