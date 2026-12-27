import Foundation

/// Held by the one running app. The kernel lets go of it when the process ends, however it ends.
public final class InstanceLock {
    public enum Outcome {
        case acquired(InstanceLock)
        case heldByAnother
        /// The lock file cannot be used. No reason to keep the app from starting: the device has
        /// a lock of its own.
        case unavailable
    }

    private let descriptor: Int32

    private init(descriptor: Int32) { self.descriptor = descriptor }

    deinit { close(descriptor) }

    public static func acquire(in directory: URL) -> Outcome {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let descriptor = open(directory.appendingPathComponent("app.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return .unavailable }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let isHeld = errno == EWOULDBLOCK
            close(descriptor)
            return isHeld ? .heldByAnother : .unavailable
        }
        return .acquired(InstanceLock(descriptor: descriptor))
    }
}
