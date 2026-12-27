/// The operating system the keyboard lays its keys out for, measured on model 0xA3 on 2026-12-26
/// by watching the config while the manual's shortcuts were pressed:
/// research/os-mode-watch-20261226.log. Nothing else in the config moves with them. This tool
/// only reads the mode. The web UI's check.mjs reads these cases.
enum OSMode: UInt8, CaseIterable {
    /// Fn + W. Also what the keyboard is in after it has reset itself.
    case windows = 0
    /// Fn + Q
    case android = 1
    /// Fn + E
    case mac = 2
    /// Fn + R
    case ios = 3

    static let configOffset = 27
}
