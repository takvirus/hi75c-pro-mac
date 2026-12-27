import Foundation

/// The file in which the app keeps the settings it writes from over Bluetooth. Without it the app knows
/// none, and writes no lighting until it has read all of them over the 2.4G receiver again.
///
/// It is named here only so that the command line can take it away: that changes the keyboard over the
/// cable without the app seeing it. Nothing in this module reads it.
public enum WirelessSettingsFile {
    public static let name = "bluetooth-known.json"

    /// Only ever a file. If it cannot be removed, nothing can be saved in that folder either, and a
    /// write over the cable, which makes a backup first, does not happen.
    public static func remove(in directory: URL) { _ = unlink(directory.appendingPathComponent(name).path) }
}
