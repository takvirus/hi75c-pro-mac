import AppKit
import Hi75AppSupport
import Hi75Core
import Hi75USB

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let appName = "Hi75C Pro"

    private let options: LaunchOptions
    private let language: LanguageSetting
    private let setup: SetupSetting
    private let experiments: ExperimentsSetting
    private var instanceLock: InstanceLock?
    private var window: WebWindow?
    private var smokeRunner: SmokeRunner?
    private var hidProbe: HIDProbe?

    /// `store` holds the user's choice of language and how far the setup guide is. A check shows any
    /// language, and the guide only when asked to, without saving either.
    init(options: LaunchOptions, language: Language, store: PreferencesStore) {
        self.options = options
        self.language = LanguageSetting(language, store: options.isUnattended ? nil : store) { language in
            DispatchQueue.main.async { MainMenu.show(language) }
        }
        setup = options.isUnattended
            ? SetupSetting(SetupProgress(step: options.smoke?.setupStep, isComplete: options.smoke?.setupStep == nil), store: nil)
            : SetupSetting(store.load().setup ?? SetupProgress(), store: store)
        experiments = ExperimentsSetting(store: options.isUnattended ? nil : store)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(appName: Self.appName, in: language.current)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let smoke = options.smoke {
            let runner = SmokeRunner(options: smoke, language: language, setup: setup)
            smokeRunner = runner
            runner.start()
            return
        }
        if let options = options.hidProbe {
            let probe = HIDProbe(options: options)
            hidProbe = probe
            probe.start()
            return
        }
        switch InstanceLock.acquire(in: SystemKeyboard.supportDirectory) {
        case .acquired(let lock): instanceLock = lock
        case .heldByAnother:
            if let running = otherInstance() {
                NSApp.yieldActivation(to: running)
                running.activate(from: .current, options: .activateAllWindows)
            }
            exit(0)
        case .unavailable: break
        }
        let window = WebWindow(language: language, setup: setup, experiments: experiments, isDeveloper: options.isDeveloper) { [weak self] in
            DispatchQueue.main.async { self?.reopen() }
        }
        self.window = window
        window.show()
    }

    /// The menu item.
    @objc func openSetup(_ sender: Any?) {
        window?.show()
        window?.openSetup()
    }

    /// Starts the app anew and quits this one, the usual way, so that a write in progress ends first.
    private func reopen() {
        instanceLock = nil // or the new one would hand over to this one and quit
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            let hasFailed = error != nil
            DispatchQueue.main.async { [self] in
                guard hasFailed else { return NSApp.terminate(nil) }
                if case .acquired(let lock) = InstanceLock.acquire(in: SystemKeyboard.supportDirectory) { instanceLock = lock }
                window?.showAlert(.warning, AppStrings.notReopened, AppStrings.notReopenedDetail)
            }
        }
    }

    /// Checks are not counted: they have no Dock icon and end by themselves.
    private func otherInstance() -> NSRunningApplication? {
        guard let identifier = Bundle.main.bundleIdentifier else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .first { $0 != .current && $0.activationPolicy == .regular }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Waits for a write in progress: it is only safe once it has been read back.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let window else { return .terminateNow }
        window.closeBridge { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
