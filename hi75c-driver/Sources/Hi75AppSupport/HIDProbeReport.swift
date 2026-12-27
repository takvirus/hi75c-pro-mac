import Foundation
import Hi75Core

/// The contents of `report.json`. A value that is missing was not measured.
public struct HIDProbeReport: Codable, Equatable, Sendable {
    public struct Status: Codable, Equatable, Sendable {
        public let code: String
        public let name: String

        public init(_ value: Int32) {
            let bits = UInt32(bitPattern: value)
            code = String(format: "0x%08X", bits)
            name = Self.names[bits] ?? "unknown"
        }

        /// From IOReturn.h: the ones opening a device or sending to it can plausibly give.
        private static let names: [UInt32: String] = [
            0: "kIOReturnSuccess", 0xE000_02BC: "kIOReturnError", 0xE000_02BD: "kIOReturnNoMemory",
            0xE000_02BE: "kIOReturnNoResources", 0xE000_02BF: "kIOReturnIPCError", 0xE000_02C0: "kIOReturnNoDevice",
            0xE000_02C1: "kIOReturnNotPrivileged", 0xE000_02C2: "kIOReturnBadArgument",
            0xE000_02C5: "kIOReturnExclusiveAccess", 0xE000_02C7: "kIOReturnUnsupported",
            0xE000_02C9: "kIOReturnInternalError", 0xE000_02CA: "kIOReturnIOError", 0xE000_02CD: "kIOReturnNotOpen",
            0xE000_02CF: "kIOReturnNotWritable", 0xE000_02D5: "kIOReturnBusy", 0xE000_02D6: "kIOReturnTimeout",
            0xE000_02D7: "kIOReturnOffline", 0xE000_02D8: "kIOReturnNotReady", 0xE000_02D9: "kIOReturnNotAttached",
            0xE000_02E2: "kIOReturnNotPermitted", 0xE000_02E3: "kIOReturnNoPower", 0xE000_02E7: "kIOReturnUnderrun",
            0xE000_02E8: "kIOReturnOverrun", 0xE000_02E9: "kIOReturnDeviceError", 0xE000_02EB: "kIOReturnAborted",
            0xE000_02ED: "kIOReturnNotResponding", 0xE000_02F0: "kIOReturnNotFound",
        ]
    }

    public struct Access: Codable, Equatable, Sendable {
        public var checkBefore: String?
        /// Set just before the call, so a report cut short still says that macOS was asked.
        public var requestWasCalled = false
        public var requestReturned: Bool?
        public var checkAfterRequest: String?
        public var result: String?
    }

    public struct Report: Codable, Equatable, Sendable {
        public let id: String
        public let kind: HIDField.Kind
        /// Without the report id byte. Missing in the system's reading, which does not add up.
        public let bits: Int?
        public let bytes: Int?
        public let usagePages: [String]

        public static func summary(of fields: [HIDField], withSizes: Bool) -> [Report] {
            HIDField.Kind.allCases.flatMap { kind in
                Dictionary(grouping: fields.filter { $0.kind == kind }, by: \.reportID).sorted { $0.key < $1.key }.map { id, group in
                    let bits = group.reduce(0) { $0 + $1.bits }
                    return Report(
                        id: Hex.byte(id), kind: kind, bits: withSizes ? bits : nil, bytes: withSizes ? (bits + 7) / 8 : nil,
                        usagePages: Set(group.flatMap(\.usagePages)).sorted().map(HIDProbeReport.word))
                }
            }
        }
    }

    /// Only ever made from bytes that passed `VendorReportFilter`.
    public struct Frame: Codable, Equatable, Sendable {
        public let seconds: Double
        public let reportID: String
        public let bytes: String

        public init(seconds: Double, bytes: [UInt8]) {
            self.seconds = seconds
            reportID = bytes.first.map(Hex.byte) ?? ""
            self.bytes = Hex.string(bytes)
        }
    }

    public struct Usage: Codable, Equatable, Sendable {
        public let page: String
        public let usage: String

        public init?(page: Int?, usage: Int?) {
            guard let page, let usage else { return nil }
            self.page = HIDProbeReport.word(page)
            self.usage = HIDProbeReport.word(usage)
        }
    }

    public struct Device: Codable, Equatable, Sendable {
        public var product: String?
        public var transport: String?
        public var vendorID: String?
        public var productID: String?
        public var primaryUsage: Usage?
        public var usagePairs: [Usage] = []
        public var maxInputReportSize: Int?
        public var maxOutputReportSize: Int?
        public var maxFeatureReportSize: Int?
        public var reportDescriptor: String?
        public var reports: [Report]?
        public var systemReports: [Report]?
        public var loggableInputReports: [String] = []
        public var notes: [String] = []

        public var open: Status?
        public var close: Status?
        public var vendorFrames: [Frame] = []
        /// How many reports came in whose bytes were not kept, by report id.
        public var countedOnly: [String: Int] = [:]

        public init() {}
    }

    public struct Request: Codable, Equatable, Sendable {
        /// `not_requested`, `not_run`, `sending` (no answer from the system yet) or `sent`.
        public var status = "not_requested"
        public var reason: String?
        public var name: String?
        public var deviceIndex: Int?
        public var bytesSent: String?
        public var bufferLength: Int?
        public var reportIDArgument: String?
        public var isReportIDInBuffer: Bool?
        public var whyReportIDInBuffer: String?
        public var result: Status?
        public var secondsToSend: Double?
        public var replyFrames: [Frame] = []
        public var reply: WirelessReply?
    }

    public var appVersion: String?
    public var startedAt: String?
    public var listenSeconds: Int
    /// `started`, `finished` or `timed_out`; a file that says `started` is from a run that broke off.
    public var outcome = "started"
    public var access = Access()
    public var enumeration: Status?
    public var wiredDeviceIsPresent: Bool?
    public var devices: [Device] = []
    public var listen: String?
    public var request = Request()

    public init(listenSeconds: Int) { self.listenSeconds = listenSeconds }

    public static func word(_ value: some BinaryInteger) -> String { String(format: "0x%04X", Int(value)) }
}

/// Holds the report while the probe runs. Usable from any thread: the time limit has to work
/// when the main thread is stuck in a call to the system.
public final class HIDProbeRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private let directory: URL
    private let start = ProcessInfo.processInfo.systemUptime
    private var current: HIDProbeReport
    private var lines: [String] = []

    public init(directory: URL, report: HIDProbeReport) {
        self.directory = directory
        current = report
    }

    public var seconds: Double { ((ProcessInfo.processInfo.systemUptime - start) * 1000).rounded() / 1000 }
    public var report: HIDProbeReport { lock.withLock { current } }

    public func update(_ change: (inout HIDProbeReport) -> Void) { lock.withLock { change(&current) } }

    public func log(_ line: String) {
        let time = String(format: "%8.3f  ", seconds)
        lock.withLock { lines.append(time + line) }
    }

    /// Writes both files as things stand now. Done after every step, so a crash loses little.
    public func save() throws {
        try lock.withLock {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(current).write(to: directory.appendingPathComponent("report.json"), options: .atomic)
            try Data((lines.joined(separator: "\n") + "\n").utf8)
                .write(to: directory.appendingPathComponent("probe.log"), options: .atomic)
        }
    }
}
