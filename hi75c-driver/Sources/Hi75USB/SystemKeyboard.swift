import Foundation
import Hi75Core

/// Wires Hi75Core to the real keyboard. The command line and the app both start here, so they
/// share one support folder, one lock file and one way to open the device.
public enum SystemKeyboard {
    public static var supportDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Hi75C", isDirectory: true)
    }

    private static let openTransport: @Sendable () throws -> Transport = { try LibUSBTransport() }

    /// `isCheck`: for `--smoke`, which must leave no trace.
    public static func controller(isCheck: Bool) -> Controller {
        Controller(
            openTransport: openTransport,
            listDevices: { try USBDevices.list() },
            supportDirectory: supportDirectory,
            criticalSection: .deferringSignals,
            isCheck: isCheck)
    }

    public static func commandLineContext(language: Language, catchInterrupt: @escaping () -> () -> Bool) -> CLIContext {
        CLIContext(
            openTransport: openTransport,
            listDevices: { try USBDevices.list() },
            out: { try ConsoleOutput.write($0, to: .standardOutput) },
            err: { try ConsoleOutput.write($0, to: .standardError) },
            readLine: { Swift.readLine() },
            now: { Date() },
            sleep: { Thread.sleep(forTimeInterval: $0) },
            catchInterrupt: catchInterrupt,
            criticalSection: .deferringSignals,
            supportDirectory: supportDirectory,
            language: language)
    }
}
