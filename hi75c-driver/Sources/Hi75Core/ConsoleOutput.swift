import Foundation

/// Output that cannot end the process: with `hi75ctl … | head -1` the reader goes away early.
public enum ConsoleOutput {
    /// Call once at start. Writing to a closed pipe then fails instead of killing the process.
    public static func ignoreClosedPipes() { signal(SIGPIPE, SIG_IGN) }

    /// Throws when the text cannot be written. Never use `FileHandle.write(_:)`, which crashes.
    public static func write(_ line: String, to file: FileHandle) throws {
        try file.write(contentsOf: Data((line + "\n").utf8))
    }
}
