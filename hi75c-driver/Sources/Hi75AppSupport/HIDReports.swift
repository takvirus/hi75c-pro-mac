import Foundation

/// One group of data bits in a report, and what the device says they mean.
public struct HIDField: Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case input, output, feature }

    public let kind: Kind
    /// 0 when the device does not number its reports.
    public let reportID: UInt8
    /// Every usage page that could apply to the bits.
    public let usagePages: Set<UInt16>
    public let bits: Int

    public init(kind: Kind, reportID: UInt8, usagePages: Set<UInt16>, bits: Int) {
        self.kind = kind
        self.reportID = reportID
        self.usagePages = usagePages
        self.bits = bits
    }
}

/// Reads the two descriptions macOS has of a device's reports. Both functions answer nil when
/// anything is unclear: `VendorReportFilter` builds on them, and a wrong guess there would let
/// typed text into a file.
public enum HIDReportLayout {
    /// Follows the item format of the USB HID specification 1.11, section 6.2.2.
    public static func fields(inDescriptor descriptor: [UInt8]) -> [HIDField]? {
        struct Globals {
            var usagePage: UInt16 = 0
            var reportSize = 0
            var reportCount = 0
            var id: UInt8 = 0
        }
        var globals = Globals()
        var saved: [Globals] = []
        var ownPages: Set<UInt16> = [] // usages can carry a page of their own
        var fields: [HIDField] = []
        var position = 0
        while position < descriptor.count {
            let prefix = descriptor[position]
            guard prefix != 0xFE else { return nil } // a long item; none are defined
            let start = position + 1
            position = start + [0, 1, 2, 4][Int(prefix & 3)]
            guard position <= descriptor.count else { return nil }
            let value = descriptor[start..<position].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }

            func add(_ kind: HIDField.Kind) {
                fields.append(HIDField(
                    kind: kind, reportID: globals.id, usagePages: ownPages.union([globals.usagePage]),
                    bits: globals.reportSize * globals.reportCount))
                ownPages = []
            }
            switch (type: prefix >> 2 & 3, tag: prefix >> 4) {
            case (0, 8): add(.input)
            case (0, 9): add(.output)
            case (0, 11): add(.feature)
            case (0, 10), (0, 12): ownPages = [] // a collection begins or ends
            case (0, _): return nil
            case (1, 0):
                guard let page = UInt16(exactly: value) else { return nil }
                globals.usagePage = page
            case (1, 7), (1, 9):
                guard value <= 0xFFFF else { return nil }
                if prefix >> 4 == 7 { globals.reportSize = Int(value) } else { globals.reportCount = Int(value) }
            case (1, 8):
                guard let id = UInt8(exactly: value), id != 0 else { return nil }
                globals.id = id
            case (1, 10): saved.append(globals)
            case (1, 11):
                guard let last = saved.popLast() else { return nil }
                globals = last
            case (1, 1...6): break // limits and units
            case (2, 0...2): if position - start == 4 { ownPages.insert(UInt16(value >> 16)) }
            case (2, _): break
            default: return nil
            }
        }
        return fields
    }

    /// The system's own reading: the `Elements` property of the device in the I/O registry.
    /// Sizes are not taken over, because the tree lists the parts of a field next to the field.
    public static func fields(inElementTree tree: Any?) -> [HIDField]? {
        guard let elements = tree as? [[String: Any]] else { return nil }
        var fields: [HIDField] = []
        for element in elements {
            guard let type = element["Type"] as? Int, let page = (element["UsagePage"] as? Int).flatMap(UInt16.init(exactly:)),
                let id = (element["ReportID"] as? Int).flatMap(UInt8.init(exactly:))
            else { return nil }
            let kind: HIDField.Kind?
            switch type {
            case 513: kind = nil // a collection
            // One placeholder per report id of the device, whatever that report holds
            // (IOHIDDeviceTypes.h: kIOHIDElementTypeInput_NULL).
            case 5 where page == 0: kind = nil
            case 1...5: kind = .input
            case 129: kind = .output
            case 257: kind = .feature
            default: return nil
            }
            if let kind { fields.append(HIDField(kind: kind, reportID: id, usagePages: [page], bits: 0)) }
            if let children = element["Elements"] {
                guard let inner = self.fields(inElementTree: children) else { return nil }
                fields += inner
            }
        }
        return fields
    }

    /// What to tell the reader when the system's reading cannot allow any input report. A tree that
    /// parses but holds no input field is most likely incomplete, and would otherwise pass unnoticed.
    public static func problem(inSystemFields fields: [HIDField]?) -> String? {
        guard let fields else { return "the system's element tree is missing or could not be understood" }
        guard !fields.contains(where: { $0.kind == .input }) else { return nil }
        return "the system's element tree contains no input field: it was probably read without its nested elements"
    }

    public static func isVendorPage(_ page: UInt16) -> Bool { page >= 0xFF00 }
}

/// PRIVACY: Input Monitoring lets this process see what the user types. This is the one place
/// that decides which received bytes may be kept.
public enum VendorReportFilter {
    /// The input reports made of nothing but vendor-defined fields. Empty when the device does
    /// not number its reports: then keys and vendor data cannot be told apart.
    static func vendorOnlyInputs(_ fields: [HIDField]) -> Set<UInt8> {
        guard fields.allSatisfy({ $0.reportID != 0 }) else { return [] }
        let inputs = fields.filter { $0.kind == .input }
        let others = inputs.filter { !$0.usagePages.allSatisfy(HIDReportLayout.isVendorPage) }
        return Set(inputs.map(\.reportID)).subtracting(others.map(\.reportID))
    }

    /// The raw descriptor and the system's reading of it have to agree; a missing one allows nothing.
    public static func loggableInputs(descriptor: [HIDField]?, system: [HIDField]?) -> Set<UInt8> {
        guard let descriptor, let system else { return [] }
        return vendorOnlyInputs(descriptor).intersection(vendorOnlyInputs(system))
    }

    /// Nil unless the bytes may be kept. The id has to stand in the data as well, so that a
    /// report delivered under a wrong id is not kept either.
    public static func bytesToKeep(of report: some Collection<UInt8>, id: UInt32, loggable: Set<UInt8>) -> [UInt8]? {
        guard let id = UInt8(exactly: id), loggable.contains(id), report.first == id else { return nil }
        return Array(report)
    }
}
