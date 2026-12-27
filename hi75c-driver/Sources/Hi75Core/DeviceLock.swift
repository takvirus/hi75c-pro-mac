import Foundation

/// Keeps every other user of the keyboard out while `work` runs: other threads of this process
/// and other processes (the app, a second `hi75ctl`) alike.
///
/// The file lock alone would do for processes; the in-process lock is outermost so that threads
/// queue without touching the file. The kernel drops the file lock when a process dies, so a
/// crash cannot leave the keyboard locked. Not reentrant: nesting waits for itself and fails.
final class DeviceLock {
    static let defaultTimeout: TimeInterval = 3
    private static let pollInterval: TimeInterval = 0.05
    private static let processLock = NSLock()

    private let url: URL
    private let timeout: TimeInterval

    init(url: URL, timeout: TimeInterval = DeviceLock.defaultTimeout) {
        self.url = url
        self.timeout = timeout
    }

    static func url(in supportDirectory: URL) -> URL { supportDirectory.appendingPathComponent("device.lock") }

    func exclusively<T>(_ work: () throws -> T) throws -> T {
        let deadline = Date(timeIntervalSinceNow: timeout)
        guard Self.processLock.lock(before: deadline) else { throw Hi75Error.busy }
        defer { Self.processLock.unlock() }
        let descriptor = try acquireFile(until: deadline)
        defer { close(descriptor) } // releases the file lock
        return try work()
    }

    /// Opens the file anew each time: a file lock belongs to the open file, not to the process.
    private func acquireFile(until deadline: Date) throws -> Int32 {
        try Storage.perform {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw failure() }
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else {
                defer { close(descriptor) }
                throw failure()
            }
            guard Date() < deadline else {
                close(descriptor)
                throw Hi75Error.busy
            }
            Thread.sleep(forTimeInterval: Self.pollInterval)
        }
        return descriptor
    }

    private func failure() -> Hi75Error { .file(LocalizedText(verbatim: "\(url.path): \(String(cString: strerror(errno)))")) }
}
