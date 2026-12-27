import Foundation

@testable import Hi75Core

/// Behaves like the real device: holds state, answers reads with framed replies, applies
/// writes from the wire frame, and records everything in order. Faults can be switched on.
final class MockKeyboard: Transport {
    enum Call: Equatable {
        case read(ReadCommand)
        case write([UInt8])
        case writePalette([UInt8])
        case sleep(TimeInterval)
        /// Added by the harness, so that prints and transfers share one ordered log.
        case output(String)

        var isTransfer: Bool {
            switch self {
            case .read, .write, .writePalette: return true
            case .sleep, .output: return false
            }
        }
    }

    var modelID: UInt8 = 0xA3
    var config: [UInt8]
    var palette = Fixture.realPalette
    private(set) var calls: [Call] = []

    var ignoresWrites = false
    /// How many of the next writes have one byte corrupted on arrival, and where.
    var writesToCorrupt = 0
    var corruptOffset = 30
    var corruptPaletteOffset = 200
    /// How many reads of a block fail once a write of it has been attempted.
    var readFailuresAfterWrite = 0
    /// How many of the next config reads end in 00 00, as some do while keys are being pressed.
    var readsWithoutTrailer = 0
    /// The Nth transfer (1-based, reads and writes) fails without reaching the device.
    var failingTransfer: Int?
    /// From the Nth transfer on, everything fails, as if the cable was pulled.
    var unpluggedFromTransfer = Int.max
    /// Time spent inside each transfer, to expose calls that overlap.
    var transferDuration: TimeInterval = 0
    /// Called at the start of each transfer.
    var onTransfer: () -> Void = {}

    private let lock = NSLock()
    private var transfersInFlight = 0
    private(set) var mostTransfersInFlight = 0

    init(_ config: ValidatedConfig = Fixture.real) { self.config = config.bytes }

    var writes: [[UInt8]] { calls.compactMap { if case .write(let block) = $0 { return block } else { return nil } } }
    var paletteWrites: [[UInt8]] {
        calls.compactMap { if case .writePalette(let bytes) = $0 { return bytes } else { return nil } }
    }
    var transferCount: Int { calls.count(where: \.isTransfer) }

    func sleep(_ seconds: TimeInterval) { lock.withLock { calls.append(.sleep(seconds)) } }

    func noteOutput(_ text: String) { lock.withLock { calls.append(.output(text)) } }

    func read(_ cmd: ReadCommand) throws -> [UInt8] {
        try transfer(.read(cmd)) {
            switch cmd {
            case .model: return Fixture.reply(.model, [0x03, 0, 0, 0, 0, modelID])
            case .palette:
                if !paletteWrites.isEmpty, readFailuresAfterWrite > 0 {
                    readFailuresAfterWrite -= 1
                    throw Hi75Error.usb(operation: Strings.receivingReply, code: LocalizedText(verbatim: "LIBUSB_ERROR_TIMEOUT"))
                }
                return Fixture.reply(.palette, palette)
            case .config:
                if !writes.isEmpty, readFailuresAfterWrite > 0 {
                    readFailuresAfterWrite -= 1
                    throw Hi75Error.usb(operation: Strings.receivingReply, code: LocalizedText(verbatim: "LIBUSB_ERROR_TIMEOUT"))
                }
                if readsWithoutTrailer > 0 {
                    readsWithoutTrailer -= 1
                    return Fixture.reply(.config, config.dropLast(2) + [0, 0])
                }
                return Fixture.reply(.config, config)
            }
        }
    }

    func writeConfig(_ block: ValidatedConfig) throws {
        // Interpret the wire frame, as the firmware would.
        let frame = FrameBuilder.configWriteFrame(block)
        precondition(Array(frame.prefix(8)) == [0x06, 0x04, 0, 0, 1, 0, 0x80, 0] && frame.count == 520)
        try transfer(.write(Array(frame[8..<136]))) {
            guard !ignoresWrites else { return }
            config = Array(frame[8..<136])
            if writesToCorrupt > 0 {
                writesToCorrupt -= 1
                config[corruptOffset] ^= 0x01
            }
        }
    }

    func writePalette(_ palette: ValidatedPalette) throws {
        let frame = FrameBuilder.paletteWriteFrame(palette)
        precondition(Array(frame.prefix(8)) == [0x06, 0x0A, 0, 0, 1, 0, 0, 0x02] && frame.count == 520)
        try transfer(.writePalette(Array(frame[8...]))) {
            guard !ignoresWrites else { return }
            self.palette = Array(frame[8...])
            if writesToCorrupt > 0 {
                writesToCorrupt -= 1
                self.palette[corruptPaletteOffset] ^= 0x01
            }
        }
    }

    private func transfer<T>(_ call: Call, _ body: () throws -> T) throws -> T {
        lock.withLock {
            calls.append(call)
            transfersInFlight += 1
            mostTransfersInFlight = max(mostTransfersInFlight, transfersInFlight)
        }
        defer { lock.withLock { transfersInFlight -= 1 } }
        onTransfer()
        if transferDuration > 0 { Thread.sleep(forTimeInterval: transferDuration) }
        if transferCount == failingTransfer || transferCount >= unpluggedFromTransfer {
            throw Hi75Error.usb(operation: Strings.sendingReadRequest, code: LocalizedText(verbatim: "LIBUSB_ERROR_NO_DEVICE"))
        }
        return try body()
    }
}

extension Fixture {
    /// Config dumped from the user's keyboard on 2026-12-25.
    static let real = ValidatedConfig(Hex.parse(
        "00030302000004040700082003000000" + "00000100020100FF0200000301000301"
            + "00000000000000000000000000000000" + "000000000000000082FF043704370437"
            + "04370437043704370037043704370437" + "04270417043704370427043704370437"
            + "04370747074707440744074407440744" + "07440744040004040404040404045AA5")!)!

    /// The palette in the backups 20261225-235937 and 20261226-104447 of the user's keyboard.
    static let realPalette: [UInt8] =
        (0..<23).flatMap { _ in Hex.parse("ff000000ff000000ffffff00ff00ff00ffffffffff")! }
            + Hex.parse("0300000000a301000000000000000000000000000000005aa500100000")!

    static func realPalette(_ values: [Int: UInt8]) -> [UInt8] {
        var bytes = realPalette
        for (offset, value) in values { bytes[offset] = value }
        return bytes
    }

    /// A read is the only way to one.
    static func validatedPalette(_ values: [Int: UInt8] = [:]) throws -> ValidatedPalette {
        let keyboard = MockKeyboard()
        keyboard.palette = realPalette(values)
        return try Session.open(keyboard).readValidatedPalette()
    }

    static func real(_ values: [Int: UInt8]) -> ValidatedConfig {
        var bytes = real.bytes
        for (offset, value) in values { bytes[offset] = value }
        return ValidatedConfig(bytes)!
    }

    static func calibration(_ base: Int = 58, max: Int = 4) -> Calibration {
        try! Calibration(evidence: evidence(base, max: max), measuredAt: "2026-12-26T00:00:00Z")
    }

    static func hex(_ values: [Int: UInt8] = [:]) -> String { Hex.compact(real(values).bytes) }

    /// What the wizard would measure on effect 8 of a keyboard whose slots start at `base`.
    static func evidence(_ base: Int = 58, max: Int = 4, faster: Bool? = true) -> CalibrationEvidence {
        let slot = base + 14
        return CalibrationEvidence(
            before: hex([slot: 0]), after: hex([slot: 1]), maxSnapshot: hex([slot: UInt8(max)]),
            speedBefore: faster.map { _ in hex([slot + 1: 0x27]) },
            speedAfter: faster.map { hex([slot + 1: $0 ? 0x37 : 0x17]) })
    }

    static func json(_ evidence: CalibrationEvidence) -> String {
        String(decoding: try! JSONEncoder().encode(evidence), as: UTF8.self)
    }

    static let date = Date(timeIntervalSince1970: 1_800_000_000)
}

/// A temporary folder that disappears with the object.
final class TemporaryFolder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("hi75-" + UUID().uuidString)
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
}
