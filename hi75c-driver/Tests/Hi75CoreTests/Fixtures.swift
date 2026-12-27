import Foundation
import XCTest

@testable import Hi75Core

/// Answers reads from canned data and records what was asked. For anything that writes, use
/// `MockKeyboard`.
final class MockTransport: Transport {
    private(set) var commands: [ReadCommand] = []
    var modelReply = Fixture.modelReply
    /// Successive config reads; the last one repeats.
    var configs: [ConfigBlock]
    var configReply: ((ConfigBlock) throws -> [UInt8]) = { Fixture.reply(.config, $0.bytes) }
    var paletteReply = Fixture.reply(.palette, Fixture.palette)

    init(configs: [ConfigBlock] = [Fixture.config()]) { self.configs = configs }

    func read(_ cmd: ReadCommand) throws -> [UInt8] {
        commands.append(cmd)
        switch cmd {
        case .model: return modelReply
        case .config: return try configReply(configs.count > 1 ? configs.removeFirst() : configs[0])
        case .palette: return paletteReply
        }
    }

    func writeConfig(_ block: ValidatedConfig) throws { XCTFail("a read-only command wrote to the keyboard") }
    func writePalette(_ palette: ValidatedPalette) throws { XCTFail("a read-only command wrote to the keyboard") }
}

extension Error {
    /// What the user reads.
    var vi: String { LocalizedText(describing: self).vi }
    var en: String { LocalizedText(describing: self).en }
}

enum Fixture {
    /// Reply captured from a real Hi75C Pro, padded to the wire length.
    static let modelReply: [UInt8] = pad([0x06, 0x82, 0x01, 0x00, 0x01, 0x00, 0x06, 0x00, 0x03, 0x00, 0x00, 0x00, 0x00, 0xA3])
    static let palette: [UInt8] = (0..<512).map { UInt8($0 & 0xFF) }

    static func pad(_ bytes: [UInt8]) -> [UInt8] { bytes + [UInt8](repeating: 0, count: 520 - bytes.count) }

    static func reply(_ cmd: ReadCommand, _ data: [UInt8]) -> [UInt8] {
        pad(Array(FrameBuilder.readFrame(cmd).prefix(8)) + data)
    }

    static func config(effect: UInt8 = 5, _ values: [Int: UInt8] = [:]) -> ConfigBlock {
        var bytes = [UInt8](repeating: 0, count: 128)
        bytes[10] = effect
        bytes[126] = 0x5A
        bytes[127] = 0xA5
        for (offset, value) in values { bytes[offset] = value }
        return ConfigBlock(bytes)!
    }

    static func step(_ id: String, _ before: ConfigBlock, _ after: ConfigBlock?) -> StepResult {
        StepResult(step: LearnStep.all.first { $0.id == id }!, before: before, after: after)
    }
}

/// Runs CLI commands against mocks and a temporary support folder.
final class Harness {
    let transport: MockTransport
    /// Used instead of `transport` when set.
    var keyboard: MockKeyboard?
    var onSleep: () -> Void = {}
    let directory: URL
    var output: [String] = []
    var errors: [String] = []
    var input: [String] = []
    var sleeps: [TimeInterval] = []
    var opened = 0
    var openError: Error?
    /// Makes every print fail, as when the reader of a pipe is gone.
    var outputError: Error?
    var criticalSection = CriticalSection.unguarded
    var lockTimeout: TimeInterval = 3
    var devices: [USBDeviceID] = []
    var language = Language.vi
    /// `watch` sees Ctrl-C once it has slept this many times.
    var interruptAfterSleeps = Int.max

    init(_ transport: MockTransport = MockTransport()) throws {
        self.transport = transport
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hi75-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    var text: String { output.joined(separator: "\n") }

    func run(_ arguments: String...) -> Int32 { run(arguments) }

    func run(_ arguments: [String]) -> Int32 {
        let context = CLIContext(
            openTransport: {
                self.opened += 1
                if let error = self.openError { throw error }
                return self.keyboard ?? self.transport
            },
            listDevices: { self.devices },
            out: {
                self.keyboard?.noteOutput($0)
                if let error = self.outputError { throw error }
                self.output.append($0)
            },
            err: {
                self.keyboard?.noteOutput($0)
                self.errors.append($0)
            },
            readLine: { self.input.isEmpty ? nil : self.input.removeFirst() },
            now: { Date(timeIntervalSince1970: 1_800_000_000) },
            sleep: {
                self.sleeps.append($0)
                self.onSleep()
            },
            catchInterrupt: { { self.sleeps.count >= self.interruptAfterSleeps } },
            criticalSection: criticalSection,
            supportDirectory: directory,
            language: language,
            lockTimeout: lockTimeout,
            homeDirectory: directory)
        return CLI(context: context).run(arguments)
    }

    var lockFile: URL { directory.appendingPathComponent("device.lock") }

    /// Paths of all regular files under the temporary folder, except the lock file.
    func files() throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: directory.path).filter {
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path, isDirectory: &isDirectory)
            return !isDirectory.boolValue && $0 != "device.lock"
        }.sorted()
    }
}
