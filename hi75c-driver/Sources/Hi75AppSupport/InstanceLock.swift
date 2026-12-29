import Foundation

/// Held by the one running app. The kernel lets go of it when the process ends, however it ends.
public final class InstanceLock {
    public enum Outcome {
        case acquired(InstanceLock)
        /// By the process with this id, which is this build of the app. Nil when it did not say. Versions
        /// before 0.16 write nothing, and what an earlier process has left in the file is not theirs.
        case heldByAnother(processID: Int32?, build: String?)
        /// The lock file cannot be used. No reason to keep the app from starting: the device has
        /// a lock of its own.
        case unavailable
    }

    private let descriptor: Int32

    private init(descriptor: Int32) { self.descriptor = descriptor }

    deinit { close(descriptor) }

    /// `build`: see `BuildIdentity.text`. `isApp`: whether another process of this app has that id now.
    public static func acquire(in directory: URL, build: String, isApp: (Int32) -> Bool) -> Outcome {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let descriptor = open(directory.appendingPathComponent("app.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return .unavailable }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let isHeld = errno == EWOULDBLOCK
            let holder: (id: Int32?, build: String?) = isHeld ? says(descriptor, isApp) : (nil, nil)
            close(descriptor)
            return isHeld ? .heldByAnother(processID: holder.id, build: holder.build) : .unavailable
        }
        // Without it the other one is still found, as long as it has a window.
        // Always as long, so that nothing is left of an earlier one.
        let own = Array(("\(getpid())".padding(toLength: idLength, withPad: " ", startingAt: 0) + build.padding(toLength: buildLength, withPad: " ", startingAt: 0)).utf8)
        _ = pwrite(descriptor, own, own.count, 0)
        return .acquired(InstanceLock(descriptor: descriptor))
    }

    private static let idLength = 16
    private static let buildLength = 80

    private static func says(_ descriptor: Int32, _ isApp: (Int32) -> Bool) -> (id: Int32?, build: String?) {
        var bytes = [UInt8](repeating: 0, count: idLength + buildLength)
        let count = max(0, pread(descriptor, &bytes, bytes.count, 0))
        func text(_ part: ArraySlice<UInt8>) -> String { String(decoding: part, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
        let build = text(bytes[..<count].dropFirst(idLength))
        guard let id = Int32(text(bytes[..<count].prefix(idLength))), id > 0, isApp(id) else { return (nil, nil) }
        return (id, build.isEmpty ? nil : build)
    }
}
