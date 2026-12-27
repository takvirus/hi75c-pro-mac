import Foundation
import Hi75Core

/// Which wireless devices may be opened, and for what. The one place that decides it. The wired
/// keyboard has another vendor id, so it is never among them.
public enum WirelessTarget {
    public enum Purpose: CaseIterable, Sendable {
        /// `--hid-probe`, which a person starts: the keyboard over Bluetooth, and the 2.4G receiver.
        case probe
        /// The running app: the keyboard over Bluetooth, and of the 2.4G receiver the interface that
        /// carries the vendor's report. Never the receiver's other interface, a plain keyboard.
        case liveReader
    }

    public static let vendorID = USBDeviceID.dongle.vendor
    public static let bluetoothProductID: UInt16 = 0xFA07
    public static let receiverProductID = USBDeviceID.dongle.product

    /// `isReadable`: see `WirelessDeviceInfo`.
    public static func mayOpen(vendorID: Int?, productID: Int?, isReadable: Bool, for purpose: Purpose) -> Bool {
        guard vendorID == Int(Self.vendorID) else { return false }
        switch purpose {
        case .probe: return true
        case .liveReader: return isReadable && [bluetoothProductID, receiverProductID].map(Int.init).contains(productID)
        }
    }
}

/// Proof that an open device is the 2.4G receiver. No `ReceiverPacket` can be sent without one.
///
/// SAFETY: made in one place, from the ids of the very device that was opened. The keyboard over
/// Bluetooth has another product id, so it never gets one. `SafetyTests` pins both.
public struct ReceiverCapability: Sendable {
    public init?(vendorID: Int?, productID: Int?) {
        guard vendorID == Int(WirelessTarget.vendorID), productID == Int(WirelessTarget.receiverProductID) else { return nil }
    }
}

/// Proof that an open device is the keyboard over Bluetooth. `BluetoothPacket` cannot be sent without
/// one, and nothing else can be written with it.
///
/// SAFETY: as above. The receiver never gets one.
public struct BluetoothCapability: Sendable {
    public init?(vendorID: Int?, productID: Int?) {
        guard vendorID == Int(WirelessTarget.vendorID), productID == Int(WirelessTarget.bluetoothProductID) else { return nil }
    }
}

/// The Input Monitoring permission, as macOS states it.
public enum WirelessAccess: Equatable, Sendable {
    case granted, denied, notDetermined
    case other(UInt32)

    public var name: String {
        switch self {
        case .granted: return "granted"
        case .denied: return "denied"
        case .notDetermined: return "not_determined"
        case .other(let value): return "unknown value \(value)"
        }
    }
}

/// What the I/O registry says about a HID device: read without opening it.
public struct WirelessDeviceInfo {
    public let product: String?
    public let transport: String?
    public let vendorID: Int?
    public let productID: Int?
    /// The serial number of the device and the number the system keeps for it, as far as there are any.
    /// For telling one keyboard from another; stays on this Mac, and never goes to the log.
    public let identity: String?
    public let primaryUsage: (page: Int?, usage: Int?)
    public let usagePairs: [(page: Int?, usage: Int?)]
    public let maxInputReportSize: Int?
    public let maxOutputReportSize: Int?
    public let maxFeatureReportSize: Int?
    public let descriptor: [UInt8]?
    /// The reports by the device's own descriptor, and by the system's reading of it.
    public let fields: [HIDField]?
    public let systemFields: [HIDField]?

    /// The input reports whose content may be looked at; of all others not a byte is.
    public var loggable: Set<UInt8> { VendorReportFilter.loggableInputs(descriptor: fields, system: systemFields) }
    public var canCarryRequest: Bool { fields.map(WirelessFrame.fits) ?? false }
    /// Whether a request can be sent and its reply be read.
    public var isReadable: Bool { canCarryRequest && loggable.contains(WirelessFrame.reportNumber) }

    /// The keys are those of IOHIDKeys.h, and `Elements` of IOHIDDeviceKeys.h.
    public init(properties: [String: Any]) {
        func number(_ key: String) -> Int? { properties[key] as? Int }
        product = properties["Product"] as? String
        transport = properties["Transport"] as? String
        vendorID = number("VendorID")
        productID = number("ProductID")
        let names = ["SerialNumber", "PhysicalDeviceUniqueID"].compactMap { properties[$0] as? String }.filter { !$0.isEmpty }
        identity = names.isEmpty ? nil : names.joined(separator: " ")
        primaryUsage = (number("PrimaryUsagePage"), number("PrimaryUsage"))
        usagePairs = (properties["DeviceUsagePairs"] as? [[String: Any]] ?? []).map {
            ($0["DeviceUsagePage"] as? Int, $0["DeviceUsage"] as? Int)
        }
        maxInputReportSize = number("MaxInputReportSize")
        maxOutputReportSize = number("MaxOutputReportSize")
        maxFeatureReportSize = number("MaxFeatureReportSize")
        descriptor = (properties["ReportDescriptor"] as? Data).map { [UInt8]($0) }
        fields = descriptor.flatMap(HIDReportLayout.fields(inDescriptor:))
        systemFields = HIDReportLayout.fields(inElementTree: properties["Elements"])
    }
}
