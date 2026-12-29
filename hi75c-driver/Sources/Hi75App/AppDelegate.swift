import AppKit
import Hi75AppSupport
import Hi75Core
import Hi75USB

/// With the item in the menu bar the app may be there without a window; see `AppPresence`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let appName = "Hi75C Pro"

    private let options: LaunchOptions
    private let language: LanguageSetting
    private let setup: SetupSetting
    private let experiments: ExperimentsSetting
    private let menuBar: MenuBarSetting
    private var instanceLock: InstanceLock?
    /// The app's own, and none in a check.
    private var keyboard: KeyboardSide?
    private var window: WebWindow?
    private var item: MenuBarItem?
    private var itemActivity = ItemActivity()
    /// What was in the bundle when this process began.
    private let build = BuildIdentity(bundle: Bundle.main.bundleURL)
    /// A window was asked for, and it is to be that of the build that is on the disk now.
    private var isNewStartDue = false
    private var isReopening = false
    /// Changes chosen in the menu that are not over.
    private var writesOfMenu = 0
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
        menuBar = MenuBarSetting(store: options.isUnattended ? nil : store, loginItem: options.isUnattended ? nil : SystemLoginItem()) { _ in
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.menuBarChanged() }
        }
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
        switch acquireLock() {
        case .acquired(let lock): instanceLock = lock
        case .heldByAnother(let processID, let running):
            switch SecondStart.decide(own: build, running: running) {
            case .handOver: handOver(to: processID)
            case .takeOver:
                DistributedNotificationCenter.default().postNotificationName(Self.endRequest, object: build?.text, userInfo: nil, deliverImmediately: true)
                takeOver(from: processID, until: .now() + Self.longestWait)
            }
            return
        case .unavailable: break
        }
        start()
    }

    // MARK: Two of them

    private func acquireLock() -> InstanceLock.Outcome {
        InstanceLock.acquire(in: SystemKeyboard.supportDirectory, build: build?.text ?? "") { id in
            Self.others.contains { $0.processIdentifier == id }
        }
    }

    /// The other processes of this app.
    private static var others: [NSRunningApplication] {
        guard let identifier = Bundle.main.bundleIdentifier else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter { $0 != .current }
    }

    /// How long the running one may take to end: as long as a write does, and some.
    private static let longestWait: TimeInterval = 60

    /// It may have no window, so it is asked to open one. This one stays until the request is on its way.
    private func handOver(to processID: Int32?) {
        DistributedNotificationCenter.default().postNotificationName(Self.openRequest, object: nil, userInfo: nil, deliverImmediately: true)
        if let running = otherInstance(processID) {
            NSApp.yieldActivation(to: running)
            running.activate(from: .current, options: .activateAllWindows)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
    }

    /// Begins once the other one is gone. Until then this process touches nothing.
    private func takeOver(from processID: Int32?, until deadline: DispatchTime) {
        if case .acquired(let lock) = acquireLock() {
            instanceLock = lock
            return start()
        }
        guard DispatchTime.now() < deadline else { return handOver(to: processID) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [self] in takeOver(from: processID, until: deadline) }
    }

    /// Another build was started. It waits for this one to end, the usual way, so that a write ends first.
    @objc private func wasReplaced(_ notification: Notification) {
        let isMeant = EndRequest.isMeant(
            asking: notification.object as? String, started: build, onDisk: BuildIdentity(bundle: Bundle.main.bundleURL), hasOther: !Self.others.isEmpty)
        guard isMeant else { return }
        NSApp.terminate(nil)
    }

    private func start() {
        if instanceLock != nil {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(wasOpenedAgain), name: Self.openRequest, object: nil, suspensionBehavior: .deliverImmediately)
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(wasReplaced), name: Self.endRequest, object: nil, suspensionBehavior: .deliverImmediately)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screensSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screensWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionLeft), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionCameBack), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        itemActivity.areScreensAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        connect()
        if presence.opensWindowAtStart(isLoginStart: Self.isLoginStart) { showWindow() } else { NSApp.setActivationPolicy(.accessory) }
    }

    /// Makes the keyboard side, and the item that shows it.
    private func connect() {
        keyboard = .running(language: language, setup: setup, experiments: experiments, menuBar: menuBar) { [weak self] in
            DispatchQueue.main.async { self?.startAnew() }
        }
        keyboard?.service.observeWrites { news in
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.hasHeard(news) }
        }
        keyboard?.service.observePage {
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.pageHasChanged() }
        }
        menuBarChanged(isStarting: true)
    }

    // MARK: With a window and without

    private var presence: AppPresence {
        AppPresence(keepsInMenuBar: menuBar.keepsInMenuBar, hasWindow: window.map { !$0.isClosed } ?? false)
    }

    /// From a second start of the app to the first, which has nothing to say but that it happened.
    private static let openRequest = Notification.Name("local.hi75c.pro.open")
    /// The same from another build, which wants to be the one that runs.
    private static let endRequest = Notification.Name("local.hi75c.pro.end")

    /// Whether macOS opened the app as a login item. It says so in the event that starts the app, and there only.
    private static var isLoginStart: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// Somebody asks for the window, from the item or by opening the app once more. The files of the app may be
    /// those of another build by now.
    private func openWindow() {
        guard let keyboard else { return }
        switch WindowRequest.decide(started: build, onDisk: BuildIdentity(bundle: Bundle.main.bundleURL), isBusy: keyboard.service.isBusy) {
        case .show: showWindow()
        case .startAnew: startAnew()
        case .startAnewLater:
            startAnew()
            // The page may wait for the user, with a dialog or the calibration.
            if isNewStartDue, window != nil { showWindow() }
        }
    }

    /// Waits for a write under way, and for the page if that is in the middle of something; `hasHeard` and
    /// `pageHasChanged` tell when they are done.
    private func startAnew() {
        isNewStartDue = keyboard?.service.isBusy == true
        if !isNewStartDue { reopen() }
    }

    private func pageHasChanged() {
        item?.update()
        if isNewStartDue { startAnew() }
    }

    /// The window there is, or a new one on the same keyboard side.
    private func showWindow() {
        guard let keyboard else { return }
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            // Right after that change macOS may not take the menus of the app for those of the front one yet.
            DispatchQueue.main.async { NSApp.activate() }
        }
        if NSApp.isHidden { NSApp.unhide(nil) }
        let window = window ?? WebWindow(
            keyboard: keyboard, language: language, setup: setup, isDeveloper: options.isDeveloper)
        self.window = window
        window.onClose = { [weak self] in self?.windowClosed() }
        window.isWrittenElsewhere = writesOfMenu > 0
        item?.hasWindow = true
        window.show()
    }

    /// Without the item in the menu bar the app quits now, and that lets a write finish.
    private func windowClosed() {
        guard !presence.quitsWithLastWindow else { return }
        item?.hasWindow = false
        NSApp.hide(nil) // gives the focus back
        if !presence.isInDock { NSApp.setActivationPolicy(.accessory) }
        window?.letGo { [weak self] hasLostAChoice in
            self?.window = nil
            if hasLostAChoice { self?.item?.hasLostAChoice() }
        }
    }

    /// Puts the item there, or takes it away.
    private func menuBarChanged(isStarting: Bool = false) {
        guard let keyboard, presence.hasItem != (item != nil) else { return }
        if presence.hasItem {
            let item = MenuBarItem(service: keyboard.service, language: language) { [weak self] in self?.openWindow() }
            item.hasWindow = presence.hasWindow
            self.item = item
            keyboard.wireless?.observe { DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.item?.update() } }
        } else {
            item?.takeAway()
            item = nil
            keyboard.wireless?.observe(nil)
            // The switch is in the window, so there is one. Without either nobody could get at the app.
            if !isStarting, !presence.hasWindow { showWindow() }
        }
        watchForItem()
    }

    private func hasHeard(_ news: WriteNews) {
        if news.caller == .menu { writesOfMenu = max(0, writesOfMenu + (news.isOver ? -1 : 1)) }
        window?.isWrittenElsewhere = writesOfMenu > 0
        item?.hasHeard(news)
        if isNewStartDue { startAnew() }
    }

    private func watchForItem() {
        itemActivity.hasItem = item != nil
        keyboard?.wireless?.setHasItem(itemActivity.isSeen)
    }

    @objc private func screensSlept() {
        itemActivity.areScreensAsleep = true
        watchForItem()
    }

    @objc private func screensWoke() {
        itemActivity.areScreensAsleep = false
        watchForItem()
    }

    @objc private func sessionLeft() {
        itemActivity.isSessionAway = true
        watchForItem()
    }

    @objc private func sessionCameBack() {
        itemActivity.isSessionAway = false
        watchForItem()
    }

    func applicationDidBecomeActive(_ notification: Notification) { window?.appBecameActive() }

    @objc private func wasOpenedAgain() { openWindow() }

    /// The app was opened while it is running, from the Dock, the Finder or Spotlight.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard keyboard != nil, !presence.hasWindow else { return true }
        openWindow()
        return false
    }

    /// The menu item.
    @objc func openSetup(_ sender: Any?) {
        showWindow()
        window?.openSetup()
    }

    /// Starts the app anew and quits this one. The keyboard side is closed first, which lets what it has
    /// accepted finish: the two processes never have the keyboard together.
    private func reopen() {
        guard !isReopening, let keyboard else { return }
        isReopening = true
        keyboard.close { [self] in startAnother() }
    }

    private func startAnother() {
        instanceLock = nil // or the new one would hand over to this one and quit
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            let hasFailed = error != nil
            DispatchQueue.main.async { [self] in
                guard hasFailed else { return NSApp.terminate(nil) }
                if case .acquired(let lock) = acquireLock() { instanceLock = lock }
                goOn()
                window?.showAlert(.warning, AppStrings.notReopened, AppStrings.notReopenedDetail)
            }
        }
    }

    /// After all, with a new keyboard side, as the old one is closed for good, and a page that talks to it.
    private func goOn() {
        window?.discard()
        window = nil
        item?.takeAway()
        item = nil
        (isReopening, writesOfMenu) = (false, 0)
        connect()
        showWindow()
    }

    /// The one that holds the lock. If it did not say which it is: the one with a Dock icon, which a check
    /// does not have.
    private func otherInstance(_ processID: Int32?) -> NSRunningApplication? {
        let others = Self.others
        return others.first { $0.processIdentifier == processID } ?? others.first { $0.activationPolicy == .regular }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { presence.quitsWithLastWindow }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Waits for a write in progress: it is only safe once it has been read back.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let keyboard else { return .terminateNow }
        keyboard.close { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
