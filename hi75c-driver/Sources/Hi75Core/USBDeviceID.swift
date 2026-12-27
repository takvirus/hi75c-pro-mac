public struct USBDeviceID: Hashable, Sendable {
    public let vendor: UInt16
    public let product: UInt16

    public init(vendor: UInt16, product: UInt16) {
        self.vendor = vendor
        self.product = product
    }

    public static let wired = USBDeviceID(vendor: 0x258A, product: 0x010C)
    public static let dongle = USBDeviceID(vendor: 0x3554, product: 0xFA09)
}
