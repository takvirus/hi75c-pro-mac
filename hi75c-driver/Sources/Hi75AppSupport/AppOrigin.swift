import Foundation
import Hi75Core

/// Where the bundled pages live, as far as the web view is concerned.
public enum AppOrigin {
    public static let scheme = "hi75"
    public static let host = "app"

    /// The page, told which language to start in, and at which step to open the setup guide, if at
    /// all: as `setup` until it was completed once, as `setupAgain` after that.
    public static func start(in language: Language, setup: SetupProgress) -> URL {
        let guide = setup.stepAtLaunch.map { "&\(setup.isComplete ? "setupAgain" : "setup")=\($0.rawValue)" } ?? ""
        return URL(string: "\(scheme)://\(host)/index.html?lang=\(language.rawValue)\(guide)")!
    }

    public static func contains(_ url: URL) -> Bool {
        url.scheme?.lowercased() == scheme && url.host(percentEncoded: true)?.lowercased() == host
            && url.port == nil && url.user(percentEncoded: true) == nil
    }
}
