import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

final class HIDProbeTests: XCTestCase {
    // MARK: Request frames

    /// Derived by hand from `encodePacket(cmd, sub = 0, pktIdx = 0)` with no payload and
    /// packetCount = 1 (protocol-survey.md section 5, wirelessProtocol.ts L78-103):
    ///   body[0] = cmd, body[1] = 1, body[2] = 0, body[3] = (0 << 4) | 0 = 0, body[4...17] = 0,
    ///   body[18] = computeChecksum(body) = report id 0x13 + body[0...17].
    /// Battery: 0x13 + 0x4A + 0x01 = 0x5E. Config: 0x13 + 0x44 + 0x01 = 0x58.
    /// WebHID puts the report id 0x13 in front of the 19 bytes, which makes 20.
    func testRequestFrames() {
        XCTAssertEqual(WirelessFrame.request(.battery), [
            0x13, 0x4A, 0x01, 0x00, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x5E,
        ])
        XCTAssertEqual(WirelessFrame.request(.config), [
            0x13, 0x44, 0x01, 0x00, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x58,
        ])
        XCTAssertEqual(WirelessFrame.checksum([0xFF, 0x02]), 0x01, "wraps at 256")
    }

    func testNoOtherCommandCanBeRequested() {
        for byte in UInt8.min...UInt8.max {
            XCTAssertEqual(WirelessRead(rawValue: byte) != nil, byte == 0x4A || byte == 0x44, Hex.byte(byte))
        }
        XCTAssertEqual(WirelessRead(name: "battery"), .battery)
        XCTAssertEqual(WirelessRead(name: "config"), .config)
        for name in ["", "Config", "keymap", "write", "68", "0x44"] { XCTAssertNil(WirelessRead(name: name), name) }
    }

    func testRequestNeedsAVendorOutputReportOfTheRightSize() {
        func field(_ kind: HIDField.Kind = .output, _ id: UInt8 = 0x13, _ page: UInt16 = 0xFF02, _ bits: Int = 152) -> HIDField {
            HIDField(kind: kind, reportID: id, usagePages: [page], bits: bits)
        }
        XCTAssertTrue(WirelessFrame.fits([field(), field(.output, 1, 8, 8)]))
        XCTAssertTrue(WirelessFrame.fits([field(.output, 0x13, 0xFF02, 8), field(.output, 0x13, 0xFF02, 144)]))
        for (name, fields) in [
            ("none", []), ("input only", [field(.input)]), ("other id", [field(.output, 0x12)]),
            ("LED page", [field(.output, 0x13, 8)]), ("too small", [field(.output, 0x13, 0xFF02, 144)]),
            ("too big", [field(.output, 0x13, 0xFF02, 160)]), ("mixed", [field(), field(.output, 0x13, 8, 0)]),
        ] { XCTAssertFalse(WirelessFrame.fits(fields), name) }
    }

    // MARK: Replies

    /// As `encodePacket` builds them, independently of the code under test.
    private func packet(_ command: UInt8, count: UInt8, index: UInt8, sub: UInt8 = 0, _ payload: [UInt8]) -> [UInt8] {
        var frame: [UInt8] = [0x13, command, count, index, sub << 4 | UInt8(payload.count)] + payload
        frame += [UInt8](repeating: 0, count: 19 - frame.count)
        return frame + [UInt8(frame.reduce(0) { $0 + Int($1) } % 256)]
    }

    /// 128 bytes = 9 packets of 14 and one of 2.
    private func configPackets(_ bytes: [UInt8]) -> [[UInt8]] {
        (0..<10).map { packet(0x44, count: 10, index: UInt8($0), Array(bytes[$0 * 14..<min($0 * 14 + 14, 128)])) }
    }

    private var config: [UInt8] {
        var bytes = (0..<128).map { UInt8($0) }
        bytes.replaceSubrange(126..<128, with: [0x5A, 0xA5])
        return bytes
    }

    func testConfigIsReassembled() {
        let packets = configPackets(config)
        XCTAssertEqual(packets.map(\.count), [Int](repeating: 20, count: 10))
        let other = packet(0x4A, count: 1, index: 0, [77, 0])
        let otherSub = packet(0x44, count: 10, index: 3, sub: 1, [9])
        for (name, frames) in [
            ("in order", packets), ("backwards", packets.reversed()), ("shuffled", [7, 2, 9, 0, 4, 1, 8, 3, 6, 5].map { packets[$0] }),
            ("others in between", [other] + packets.prefix(5) + [otherSub, [0x13, 1], []] + packets.suffix(5)),
            ("one twice", packets + [packets[4]]),
        ] {
            let reply = WirelessReply(frames: frames, to: .config)
            XCTAssertNil(reply.problem, name)
            XCTAssertEqual(reply.payload, Hex.string(config), name)
            XCTAssertEqual(reply.payloadLength, 128, name)
            XCTAssertEqual(reply.endsWith5AA5, true, name)
            XCTAssertEqual(reply.cfg10, 10, name)
            XCTAssertEqual(reply.cfg27, 27, name)
        }
        var noTrailer = config
        noTrailer[127] = 0
        XCTAssertEqual(WirelessReply(frames: configPackets(noTrailer), to: .config).endsWith5AA5, false)
    }

    func testIncompleteRepliesGiveNoPayload() {
        let packets = configPackets(config)
        var damaged = packets
        damaged[6][8] ^= 1 // the checksum no longer fits
        var failed = packets
        failed[2] = packet(0x44, count: 10 | 0x80, index: 2, [])
        for (name, frames, problem) in [
            ("nothing", [], "no reply in the expected shape"),
            ("another command only", [packet(0x4A, count: 1, index: 0, [77, 0])], "no reply in the expected shape"),
            ("one missing", packets.filter { $0[3] != 3 }, "missing packets [3] of 10"),
            ("one damaged", damaged, "missing packets [6] of 10"),
            ("last missing", packets.dropLast(), "missing packets [9] of 10"),
            ("error bit", failed, "the device set the error bit"),
            ("two counts", packets + [packet(0x44, count: 9, index: 0, [])], "packet counts differ"),
            ("contradiction", packets + [packet(0x44, count: 10, index: 1, [1])], "packet 1 came twice with different data"),
            ("index too high", packets + [packet(0x44, count: 10, index: 10, [1])], "packet index beyond the count of 10"),
        ] {
            let reply = WirelessReply(frames: Array(frames), to: .config)
            XCTAssertEqual(reply.problem, problem, name)
            XCTAssertNil(reply.payload, name)
            XCTAssertNil(reply.cfg10, name)
        }
        // Complete, but not a config block: shown, not interpreted.
        let short = WirelessReply(frames: [packet(0x44, count: 1, index: 0, [1, 2])], to: .config)
        XCTAssertEqual(short.payload, "01 02")
        XCTAssertEqual(short.problem, "expected 128 bytes, got 2")
        XCTAssertNil(short.endsWith5AA5)
    }

    func testBatteryReply() {
        let reply = WirelessReply(frames: [packet(0x4A, count: 1, index: 0, [77, 0x10])], to: .battery)
        XCTAssertEqual(reply.batteryPercent, 77)
        XCTAssertEqual(reply.isCharging, true)
        XCTAssertEqual(WirelessReply(frames: [packet(0x4A, count: 1, index: 0, [5, 0xEF])], to: .battery).isCharging, false)
    }

    // MARK: Privacy

    func testBytesAreKeptForVendorOnlyReportsAlone() {
        func field(_ id: UInt8, _ pages: Set<UInt16>, _ kind: HIDField.Kind = .input) -> HIDField {
            HIDField(kind: kind, reportID: id, usagePages: pages, bits: 8)
        }
        let layouts: [(name: String, fields: [HIDField], loggable: Set<UInt8>)] = [
            ("keyboard only", [field(1, [7])], []),
            ("consumer only", [field(2, [0x0C])], []),
            ("vendor only", [field(0x13, [0xFF02])], [0x13]),
            ("both ends of the vendor range", [field(3, [0xFF00]), field(5, [0xFFFF])], [3, 5]),
            ("just below the vendor range", [field(3, [0xFEFF])], []),
            ("undefined page", [field(3, [0])], []),
            ("vendor and keyboard in one report", [field(1, [0xFF02]), field(1, [7])], []),
            ("the same, other order", [field(1, [7]), field(1, [0xFF02])], []),
            ("both pages on one field", [field(1, [0xFF02, 7])], []),
            ("a keyboard next to a vendor report", [field(1, [7]), field(2, [0x0C]), field(0x13, [0xFF02])], [0x13]),
            ("vendor output says nothing about input", [field(1, [7]), field(1, [0xFF02], .output)], []),
            ("vendor output only", [field(0x13, [0xFF02], .output)], []),
            ("no report ids", [field(0, [0xFF02])], []),
            ("some without an id", [field(0, [7]), field(0x13, [0xFF02])], []),
            ("nothing known", [], []),
        ]
        for layout in layouts {
            let loggable = VendorReportFilter.loggableInputs(descriptor: layout.fields, system: layout.fields)
            XCTAssertEqual(loggable, layout.loggable, layout.name)
            for id in UInt8.min...UInt8.max {
                let kept = VendorReportFilter.bytesToKeep(of: [id, 0x04, 0x05], id: UInt32(id), loggable: loggable)
                XCTAssertEqual(kept, layout.loggable.contains(id) ? [id, 0x04, 0x05] : nil, "\(layout.name), report \(id)")
            }
        }
    }

    func testBothDescriptionsHaveToAgree() {
        let vendor = [HIDField(kind: .input, reportID: 0x13, usagePages: [0xFF02], bits: 8)]
        let keys = [HIDField(kind: .input, reportID: 0x13, usagePages: [7], bits: 8)]
        XCTAssertEqual(VendorReportFilter.loggableInputs(descriptor: vendor, system: vendor), [0x13])
        XCTAssertEqual(VendorReportFilter.loggableInputs(descriptor: vendor, system: keys), [])
        XCTAssertEqual(VendorReportFilter.loggableInputs(descriptor: keys, system: vendor), [])
        XCTAssertEqual(VendorReportFilter.loggableInputs(descriptor: nil, system: vendor), [])
        XCTAssertEqual(VendorReportFilter.loggableInputs(descriptor: vendor, system: nil), [])
    }

    func testReportUnderAWrongIDIsNotKept() {
        XCTAssertNil(VendorReportFilter.bytesToKeep(of: [1, 0x04], id: 0x13, loggable: [0x13]), "the data say report 1")
        XCTAssertNil(VendorReportFilter.bytesToKeep(of: [], id: 0x13, loggable: [0x13]))
        XCTAssertNil(VendorReportFilter.bytesToKeep(of: [0x13], id: 0x113, loggable: [0x13]), "not cut down to a byte")
    }

    // MARK: Report layouts

    /// Interface 1 of the wired Hi75C Pro, as listed by `ioreg` on 2026-12-26. The sizes are the
    /// system's own (`InputReportElements`, less 8 bits for the id), the pages those of its element tree.
    func testRealDescriptor() throws {
        let descriptor = try XCTUnwrap(Hex.parse("""
            06010009 80A10185 01198129 83150025 01950375 01810295 01750581 01C0050C 0901A101 85021900 2AFF0215
            0026FF7F 95017510 8100C006 00FF0901 A1018503 150026FF 00092F75 08950381 02C00501 0906A101 85040507
            19042970 15002501 75019578 8102C006 00FF0901 A1018505 150026FF 00190129 02750895 05B102C0 0600FF09
            01A10185 06150026 FF007508 95070902 81001500 26FF0019 01290275 08960702 B102C005 010902A1 01850709
            01A10005 09150025 01190129 05750195 05810295 03810105 01160080 26FF7F09 30093175 10950281 06158125
            7F093875 08950181 06050C0A 38029501 8106C0C0
            """.filter { !$0.isWhitespace }))
        XCTAssertEqual(descriptor.count, 240)
        let fields = try XCTUnwrap(HIDReportLayout.fields(inDescriptor: descriptor))
        let reports = HIDProbeReport.Report.summary(of: fields, withSizes: true)
        XCTAssertEqual(reports.map { "\($0.kind.rawValue) \($0.id) \($0.bits!) \($0.usagePages.joined(separator: "+"))" }, [
            "input 0x01 8 0x0001", "input 0x02 16 0x000C", "input 0x03 24 0xFF00", "input 0x04 120 0x0007",
            "input 0x06 56 0xFF00", "input 0x07 56 0x0001+0x0009+0x000C",
            "feature 0x05 40 0xFF00", "feature 0x06 4152 0xFF00",
        ])
        XCTAssertEqual(VendorReportFilter.vendorOnlyInputs(fields), [3, 6])
    }

    func testUnclearDescriptorsAreRefused() {
        let good: [UInt8] = [0x06, 0x02, 0xFF, 0x85, 0x13, 0x75, 0x08, 0x95, 0x13, 0x09, 0x02, 0x81, 0x02]
        XCTAssertEqual(
            HIDReportLayout.fields(inDescriptor: good),
            [HIDField(kind: .input, reportID: 0x13, usagePages: [0xFF02], bits: 152)])
        // A usage with a keyboard page of its own, inside a vendor page.
        let mixed = Array(good.dropLast(4)) + [0x0B, 0x04, 0x00, 0x07, 0x00, 0x81, 0x02]
        XCTAssertEqual(HIDReportLayout.fields(inDescriptor: mixed)?.first?.usagePages, [0xFF02, 7])
        // Pop brings the keyboard page back.
        let popped: [UInt8] = [0x05, 0x07, 0x85, 0x13, 0xA4, 0x06, 0x02, 0xFF, 0xB4, 0x81, 0x02]
        XCTAssertEqual(HIDReportLayout.fields(inDescriptor: popped)?.first?.usagePages, [7])
        for (name, bad) in [
            ("cut off", Array(good.dropLast())), ("report id 0", [0x85, 0x00]), ("long item", [0xFE, 0x00, 0x00]),
            ("pop without push", [0xB4]), ("reserved item type", [0x0C]), ("unknown main item", [0xD0]),
            ("report id over 255", [0x86, 0x01, 0x01]),
        ] as [(String, [UInt8])] { XCTAssertNil(HIDReportLayout.fields(inDescriptor: bad), name) }
    }

    private func element(_ type: Int, _ id: Int, _ page: Int, _ children: [[String: Any]]? = nil) -> [String: Any] {
        var result: [String: Any] = ["Type": type, "ReportID": id, "UsagePage": page, "Usage": -1]
        result["Elements"] = children
        return result
    }

    func testSystemElementTree() {
        let tree = [
            element(513, 0, 1, [element(2, 1, 7, [element(2, 1, 0xFF00)])]),
            element(513, 0, 0xFF02, [element(1, 0x13, 0xFF02), element(129, 0x13, 0xFF02), element(257, 5, 0xFF02)]),
            element(5, 0, 0), element(5, 0x13, 0), // the placeholders every device has
        ]
        let fields = HIDReportLayout.fields(inElementTree: tree)
        XCTAssertEqual(fields?.map(\.kind), [.input, .input, .input, .output, .feature])
        XCTAssertEqual(VendorReportFilter.vendorOnlyInputs(fields ?? []), [0x13])
        for (name, bad) in [
            ("nothing", nil), ("not a list", "x"), ("unknown type", [element(6, 1, 7)]), ("page too big", [element(1, 1, 70000)]),
            ("no page", [["Type": 1, "ReportID": 1]]), ("bad child", [element(513, 0, 1, [["Type": 1]])]),
        ] as [(String, Any?)] { XCTAssertNil(HIDReportLayout.fields(inElementTree: bad), name) }
        XCTAssertEqual(HIDReportLayout.fields(inElementTree: [element(5, 1, 7)])?.map(\.usagePages), [[7]], "not a placeholder")
    }

    /// What the probe got over Bluetooth on 2026-12-26: collections stripped of their children, and placeholders.
    func testElementTreeWithoutInputFieldsIsReported() {
        let descriptor = [HIDField(kind: .input, reportID: 0x13, usagePages: [0xFF02], bits: 152)]
        let placeholders = [element(5, 0, 0), element(5, 0x13, 0)]
        func result(_ tree: Any?) -> (loggable: Set<UInt8>, problem: String?) {
            let system = HIDReportLayout.fields(inElementTree: tree)
            return (VendorReportFilter.loggableInputs(descriptor: descriptor, system: system),
                HIDReportLayout.problem(inSystemFields: system))
        }
        let output = element(129, 0x13, 0xFF02)
        for (name, tree) in [
            ("no children", [element(513, 0, 1), element(513, 0, 0xFF02)] + placeholders),
            ("output only", [element(513, 0, 0xFF02, [output])] + placeholders), ("empty", []),
        ] {
            XCTAssertEqual(result(tree).loggable, [], name)
            XCTAssertEqual(result(tree).problem?.contains("contains no input field"), true, name)
        }
        XCTAssertEqual(result(nil).problem?.contains("missing"), true)
        // The same tree with its children: usable, and nothing to report.
        let whole = result([element(513, 0, 1), element(513, 0, 0xFF02, [element(1, 0x13, 0xFF02), output])] + placeholders)
        XCTAssertEqual(whole.loggable, [0x13])
        XCTAssertNil(whole.problem)
    }

    // MARK: Arguments and files

    func testProbeArguments() throws {
        let plain = try LaunchOptions(arguments: ["--hid-probe", "/tmp/a"])
        XCTAssertEqual(plain.hidProbe, .init(outputDirectory: URL(fileURLWithPath: "/tmp/a", isDirectory: true)))
        XCTAssertEqual(plain.hidProbe?.listenSeconds, 10)
        XCTAssertNil(plain.hidProbe?.request)
        XCTAssertNil(plain.smoke)
        XCTAssertTrue(plain.isUnattended)
        XCTAssertFalse(try LaunchOptions(arguments: []).isUnattended)
        for (text, seconds) in [("1", 1), ("120", 120)] {
            let options = try LaunchOptions(arguments: ["--listen-seconds", text, "--hid-probe", "/tmp/a"])
            XCTAssertEqual(options.hidProbe?.listenSeconds, seconds)
        }
        for (name, read) in [("battery", WirelessRead.battery), ("config", .config)] {
            XCTAssertEqual(try LaunchOptions(arguments: ["--hid-probe", "/tmp/a", "--request", name]).hidProbe?.request, read)
        }
        let probe = ["--hid-probe", "/tmp/a"]
        for bad in [
            ["--hid-probe"], ["--hid-probe", "--request"], probe + ["--listen-seconds"], probe + ["--listen-seconds", "0"],
            probe + ["--listen-seconds", "121"], probe + ["--listen-seconds", "-5"], probe + ["--listen-seconds", "2.5"],
            probe + ["--request"], probe + ["--request", "palette"], probe + ["--request", "0x44"], probe + ["config"],
            ["--listen-seconds", "5"], ["--request", "battery"], probe + ["--smoke", "/tmp/b"],
        ] { XCTAssertThrowsError(try LaunchOptions(arguments: bad), "\(bad)") }
    }

    func testRecorderWritesBothFiles() throws {
        let folder = try TemporaryFolder()
        let directory = folder.url.appendingPathComponent("new/folder")
        let recorder = HIDProbeRecorder(directory: directory, report: HIDProbeReport(listenSeconds: 7))
        recorder.log("first line")
        try recorder.save()
        recorder.update { $0.outcome = "finished" }
        recorder.log("second line")
        try recorder.save()
        let saved = try JSONDecoder().decode(
            HIDProbeReport.self, from: Data(contentsOf: directory.appendingPathComponent("report.json")))
        XCTAssertEqual(saved, recorder.report)
        XCTAssertEqual(saved.outcome, "finished")
        XCTAssertEqual(saved.listenSeconds, 7)
        let log = try String(contentsOf: directory.appendingPathComponent("probe.log"), encoding: .utf8)
        XCTAssertEqual(log.split(separator: "\n").map { $0.dropFirst(10) }, ["first line", "second line"])
    }

    func testStatusNames() {
        XCTAssertEqual(HIDProbeReport.Status(0), .init(0))
        XCTAssertEqual(HIDProbeReport.Status(0).name, "kIOReturnSuccess")
        let denied = HIDProbeReport.Status(Int32(bitPattern: 0xE000_02E2))
        XCTAssertEqual(denied.code, "0xE00002E2")
        XCTAssertEqual(denied.name, "kIOReturnNotPermitted")
        XCTAssertEqual(HIDProbeReport.Status(5).name, "unknown")
    }
}
