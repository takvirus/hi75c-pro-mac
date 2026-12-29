import AppKit
import Hi75AppSupport
import Hi75USB

/// The key state macOS keeps for all keyboards together.
///
/// Measured on 2026-12-26 in a process without the Input Monitoring permission: the times of the
/// last events and the modifiers are right, while `keyState` misses ordinary keys. The reader reads
/// only with the permission; the comparison of times is there in case that is not enough.
struct SystemKeyActivity: KeyActivity {
    /// The virtual key codes there are, without Caps Lock, which counts as down for as long as it is locked.
    private static let keyCodes = (0..<128).filter { $0 != 57 }.map { CGKeyCode($0) }

    private static func secondsSince(_ type: CGEventType) -> TimeInterval {
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: type)
    }

    func secondsSinceLastKeyEvent() -> TimeInterval {
        [CGEventType.keyDown, .keyUp, .flagsChanged].map(Self.secondsSince).min() ?? 0
    }

    /// Which key it is stays in here.
    func isAnyKeyDown() -> Bool {
        let modifiers: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn]
        return Self.secondsSince(.keyDown) + 0.001 < Self.secondsSince(.keyUp)
            || !CGEventSource.flagsState(.hidSystemState).isDisjoint(with: modifiers)
            || Self.keyCodes.contains { CGEventSource.keyState(.hidSystemState, key: $0) }
    }
}

enum WirelessSystem {
    /// For the running app alone; see `KeyboardSide`.
    static func monitor(_ experiments: ExperimentsSetting) -> WirelessMonitor {
        let folder = SystemKeyboard.supportDirectory
        let log = WirelessLog(directory: folder)
        let desk = ReceiverDesk(directory: folder, setting: experiments)
        return WirelessMonitor(link: SystemWirelessLink(), desk: desk, keys: SystemKeyActivity(), log: { log.append($0, at: $1) })
    }

    /// System Settings at Privacy & Security, Input Monitoring.
    static let openSettings: @Sendable () -> Void = {
        DispatchQueue.main.async {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
        }
    }
}
