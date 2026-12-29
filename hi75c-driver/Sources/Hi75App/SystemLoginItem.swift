import Hi75AppSupport
import ServiceManagement

/// The app itself as a login item. Made in the running app only, and asked to do something only by the
/// switch on the page; see `MenuBarSetting`.
///
/// Not known: whether macOS takes an app that is signed without a certificate, as this one is. The header
/// says only that the app has to be signed. If it does not, `register` throws, and the page says so.
struct SystemLoginItem: LoginItem {
    func status() -> LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        case .notRegistered: .off
        case .notFound: .notFound
        @unknown default: .off
        }
    }

    func register() throws { try naming { try SMAppService.mainApp.register() } }
    func unregister() throws { try naming { try SMAppService.mainApp.unregister() } }

    private func naming(_ call: () throws -> Void) throws {
        do { try call() } catch let error as NSError {
            guard error.domain == SMAppServiceErrorDomain else { throw error }
            switch error.code {
            case kSMErrorAlreadyRegistered: throw LoginItemProblem.alreadyRegistered
            case kSMErrorLaunchDeniedByUser: throw LoginItemProblem.deniedByUser
            case kSMErrorInvalidSignature: throw LoginItemProblem.invalidSignature
            case kSMErrorJobNotFound: throw LoginItemProblem.notRegistered
            default: throw error
            }
        }
    }
}
