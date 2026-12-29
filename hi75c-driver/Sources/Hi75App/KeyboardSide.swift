import Foundation
import Hi75AppSupport
import Hi75Core
import Hi75USB

/// Everything between the app and the keyboard. Made once: windows come and go, and a write goes on
/// without the one it was asked for in.
struct KeyboardSide {
    let service: BridgeService
    /// Reads the wireless keyboard, and writes to it. There is none in a check.
    let wireless: WirelessMonitor?

    /// For the running app alone. `reopen` quits the app and opens it again.
    static func running(
        language: LanguageSetting, setup: SetupSetting, experiments: ExperimentsSetting, menuBar: MenuBarSetting, reopen: @escaping @Sendable () -> Void
    ) -> KeyboardSide {
        let wireless = WirelessSystem.monitor(experiments)
        return KeyboardSide(
            service: BridgeService(
                controller: SystemKeyboard.controller(isCheck: false), access: .full, wireless: wireless, language: language, setup: setup,
                menuBar: menuBar, openSettings: WirelessSystem.openSettings, reopen: reopen),
            wireless: wireless)
    }

    /// For `--smoke`: it can only look, and there is no login item to switch on.
    static func check(language: LanguageSetting, setup: SetupSetting) -> KeyboardSide {
        KeyboardSide(
            service: BridgeService(
                controller: SystemKeyboard.controller(isCheck: true), access: .readOnly, wireless: nil, language: language, setup: setup,
                openSettings: WirelessSystem.openSettings, reopen: {}),
            wireless: nil)
    }

    /// Lets what was accepted finish; see `BridgeService.close`.
    func close(completion: @escaping @MainActor @Sendable () -> Void) {
        service.close { DispatchQueue.main.async { completion() } }
    }
}
