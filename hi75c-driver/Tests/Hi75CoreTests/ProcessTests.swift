import XCTest

@testable import Hi75Core

/// What can end the process from outside: a closed output pipe and signals.
final class ProcessTests: XCTestCase {
    /// Runs the real binary, but only for its help text: that never looks for a keyboard.
    func testRealCommandOutlivesAClosedOutputPipe() throws {
        let binary = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("hi75ctl")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: binary.path), binary.path)
        for closed in [false, true] {
            let process = Process()
            let output = Pipe()
            process.executableURL = binary
            process.arguments = ["--help"]
            // Also keeps it from reading the preferences of whoever runs the tests.
            process.environment = [Language.environmentKey: "vi"]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            if closed { try output.fileHandleForReading.close() }
            try process.run()
            if !closed { // positive control: it does print
                XCTAssertTrue(String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).contains("selftest-write"))
            }
            process.waitUntilExit()
            XCTAssertEqual(process.terminationReason, .exit, "killed by signal \(process.terminationStatus)")
            XCTAssertEqual(process.terminationStatus, 0)
        }
    }

    nonisolated(unsafe) private static let received: UnsafeMutablePointer<sig_atomic_t> = {
        let count = UnsafeMutablePointer<sig_atomic_t>.allocate(capacity: 1)
        count.initialize(to: 0)
        return count
    }()

    /// The signals go to the process, and a second thread does not block them. That is also the
    /// situation in `hi75ctl`, where libusb has a thread of its own.
    func testSignalsWaitForTheEndOfACriticalSection() throws {
        let (started, stop) = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
        Thread.detachNewThread {
            started.signal()
            stop.wait()
        }
        started.wait()
        defer { stop.signal() }

        for signal in [SIGINT, SIGTERM, SIGHUP] {
            var ours = sigaction()
            var previous = sigaction()
            ours.__sigaction_u.__sa_handler = { _ in ProcessTests.received.pointee += 1 }
            sigaction(signal, &ours, &previous)
            defer { sigaction(signal, &previous, nil) }

            Self.received.pointee = 0
            kill(getpid(), signal)
            usleep(20_000)
            XCTAssertEqual(Self.received.pointee, 1, "control: outside a section it arrives at once")

            let section = CriticalSection.deferringSignals
            Self.received.pointee = 0
            let value = try section {
                kill(getpid(), signal)
                usleep(20_000)
                XCTAssertEqual(Self.received.pointee, 0)
                _ = try section { usleep(1000) } // the end of an inner section releases nothing
                XCTAssertEqual(Self.received.pointee, 0)
                return 5
            }
            XCTAssertEqual(value, 5)
            XCTAssertGreaterThan(Self.received.pointee, 0, "delivered afterwards")

            Self.received.pointee = 0
            XCTAssertThrowsError(try section { throw Hi75Error.deviceNotFound })
            XCTAssertEqual(Self.received.pointee, 0, "nothing is made up")
            kill(getpid(), signal)
            usleep(20_000)
            XCTAssertEqual(Self.received.pointee, 1, "the previous handling is back")
        }
    }
}
