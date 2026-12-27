import CLibUSB
import Hi75Core

/// Owns a libusb context. Lists devices from their descriptors, without opening them.
final class USBContext {
    private let pointer: OpaquePointer

    init() throws {
        var context: OpaquePointer?
        let status = libusb_init(&context)
        guard status == 0, let context else { throw usbError(status, during: Strings.startingUSB) }
        pointer = context
    }

    deinit { libusb_exit(pointer) }

    /// Device pointers are valid only inside `body`.
    func withDevices<T>(_ body: ([(id: USBDeviceID, device: OpaquePointer)]) throws -> T) throws -> T {
        var list: UnsafeMutablePointer<OpaquePointer?>?
        let count = libusb_get_device_list(pointer, &list)
        guard count >= 0, let list else { throw usbError(Int32(count), during: Strings.listingDevices) }
        defer { libusb_free_device_list(list, 1) }

        let devices = try (0..<count).compactMap { index -> (id: USBDeviceID, device: OpaquePointer)? in
            guard let device = list[index] else { return nil }
            var descriptor = libusb_device_descriptor()
            let status = libusb_get_device_descriptor(device, &descriptor)
            guard status == 0 else { throw usbError(status, during: Strings.readingDescriptor) }
            return (USBDeviceID(vendor: descriptor.idVendor, product: descriptor.idProduct), device)
        }
        return try body(devices)
    }
}

func usbError(_ status: Int32, during operation: LocalizedText) -> Hi75Error {
    if status == LIBUSB_ERROR_ACCESS.rawValue { return .accessDenied }
    return .usb(operation: operation, code: LocalizedText(verbatim: String(cString: libusb_error_name(status))))
}

public enum USBDevices {
    public static func list() throws -> [USBDeviceID] {
        try USBContext().withDevices { $0.map(\.id) }
    }
}
