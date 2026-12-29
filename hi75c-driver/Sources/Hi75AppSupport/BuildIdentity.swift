import Foundation
import Hi75Core

/// Which build of the app a bundle holds. Somebody who has "closed" the app, and left the item in the menu
/// bar, may drag a new version over it: then the process that runs is one build and the files are another.
public struct BuildIdentity: Equatable, Sendable {
    /// The version, the size of the executable and when it was made. Copying the app keeps all three.
    public let text: String

    init(text: String) { self.text = text }

    /// Nil when there is no whole app at that place, as while it is being copied.
    public init?(bundle: URL) {
        let contents = bundle.appendingPathComponent("Contents")
        // Not by `Bundle`, which goes on telling what it read first.
        guard let data = try? Disk.data(at: contents.appendingPathComponent("Info.plist")),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let version = info["CFBundleShortVersionString"] as? String, let name = info["CFBundleExecutable"] as? String,
            let file = try? FileManager.default.attributesOfItem(atPath: contents.appendingPathComponent("MacOS/" + name).path),
            let size = file[.size] as? Int, let date = file[.modificationDate] as? Date
        else { return nil }
        text = "\(version) \(size) \(Int(date.timeIntervalSince1970))"
    }
}

/// What to do when a window is asked for.
public enum WindowRequest: CaseIterable, Sendable {
    case show
    /// Another build has taken the place of the one that runs, and its pages do not fit this process.
    case startAnew
    /// The same, once nothing is being written any more and the page is done.
    case startAnewLater

    /// `started`: what was in the bundle when the process began. When either is not known the window is
    /// shown: there is nothing better to start. `isBusy`: see `BridgeService.isBusy`.
    public static func decide(started: BuildIdentity?, onDisk: BuildIdentity?, isBusy: Bool) -> WindowRequest {
        guard let started, let onDisk, started != onDisk else { return .show }
        return isBusy ? .startAnewLater : .startAnew
    }
}

/// Whether a request to end is what it says: any process can send the notification.
public enum EndRequest {
    /// `asking`: the build that wants to take over. `hasOther`: another process of this app is running. A build
    /// that has just taken the place of this one on the disk will do as well.
    public static func isMeant(asking: String?, started: BuildIdentity?, onDisk: BuildIdentity?, hasOther: Bool) -> Bool {
        guard let asking, asking != started?.text else { return false }
        return hasOther || (onDisk != nil && onDisk != started)
    }
}

/// What a start of the app does when there is one running already.
public enum SecondStart: CaseIterable, Sendable {
    /// Has the first one open its window, and ends.
    case handOver
    /// Has the first one end, which lets a write finish, and goes on in its place.
    case takeOver

    /// `running`: nil when the first one did not say. It then knows of no such request either.
    public static func decide(own: BuildIdentity?, running: String?) -> SecondStart {
        guard let own, let running else { return .handOver }
        return own.text == running ? .handOver : .takeOver
    }
}
