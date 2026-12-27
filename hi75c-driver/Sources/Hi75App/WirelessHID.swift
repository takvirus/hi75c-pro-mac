import Foundation
import Hi75AppSupport
import Hi75Core
import IOKit
import IOKit.hid
import IOKit.hidsystem

/// The only file that talks to IOKit: for `--hid-probe`, and for the reader of the running app.
///
/// Which device may be opened is decided by `WirelessTarget`, what may be kept of the received
/// reports by `VendorReportFilter`, and what may be sent by `WirelessRead`, `ReceiverPacket` and
/// `BluetoothPacket`, of which each goes to one kind of device.
enum WirelessHID {
    // MARK: Input Monitoring

    static func access() -> WirelessAccess {
        let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        switch access {
        case kIOHIDAccessTypeGranted: return .granted
        case kIOHIDAccessTypeDenied: return .denied
        case kIOHIDAccessTypeUnknown: return .notDetermined
        default: return .other(access.rawValue)
        }
    }

    /// Makes macOS ask the user, and may wait for the answer.
    static func requestAccess() -> Bool { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }

    // MARK: The I/O registry; opens nothing

    /// An entry of the registry, released with this object.
    final class Service {
        let entry: io_service_t
        init(_ entry: io_service_t) { self.entry = entry }
        deinit { IOObjectRelease(entry) }
    }

    static func services(vendorID: UInt16, productID: UInt16? = nil) -> (status: Int32, found: [Service]) {
        let matching = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary
        matching[kIOHIDVendorIDKey] = Int(vendorID)
        if let productID { matching[kIOHIDProductIDKey] = Int(productID) }
        var iterator: io_iterator_t = 0
        let status = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard status == KERN_SUCCESS else { return (status, []) }
        defer { IOObjectRelease(iterator) }
        var found: [Service] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 { found.append(Service(entry)) }
        return (status, found)
    }

    /// The wired keyboard is looked up and nothing else is ever done with it here.
    static func wiredServiceCount() -> Int {
        let wired = USBDeviceID.wired
        return services(vendorID: wired.vendor, productID: wired.product).found.count
    }

    /// All properties in one read: asked for on its own, the element tree comes back without the
    /// children of its collections (measured over Bluetooth on 2026-12-26).
    static func info(of service: Service) -> (status: Int32, info: WirelessDeviceInfo) {
        var copy: Unmanaged<CFMutableDictionary>?
        let status = IORegistryEntryCreateCFProperties(service.entry, &copy, kCFAllocatorDefault, 0)
        return (status, WirelessDeviceInfo(properties: copy?.takeRetainedValue() as? [String: Any] ?? [:]))
    }

    // MARK: One open device

    enum OpenError: Error {
        case notCreated, notAllowed
        case refused(Int32)
    }

    enum Report {
        /// Its content passed `VendorReportFilter`.
        case vendor([UInt8])
        /// Any other: its number, and nothing of its content.
        case other(id: UInt32)
    }

    /// Needs the Input Monitoring permission: without it, opening makes macOS ask for it.
    final class Device {
        private let device: IOHIDDevice
        private let buffer: UnsafeMutableBufferPointer<UInt8>
        private let loggable: Set<UInt8>
        private let onReport: (Report) -> Void
        /// Nil unless this is the 2.4G receiver.
        let receiver: ReceiverCapability?
        /// Nil unless this is the keyboard over Bluetooth.
        let bluetooth: BluetoothCapability?
        /// The id of its entry in the registry: another one each time a device is plugged in or
        /// connects. Nil if the system does not say.
        let entryID: UInt64?
        let identity: String?
        private var schedule: (loop: CFRunLoop, mode: CFRunLoopMode)?

        /// Opens the device, not seized: the keyboard goes on typing.
        init(_ service: Service, info: WirelessDeviceInfo, for purpose: WirelessTarget.Purpose, onReport: @escaping (Report) -> Void) throws(OpenError) {
            guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service.entry) else { throw .notCreated }
            func number(_ key: String) -> Int? { IOHIDDeviceGetProperty(device, key as CFString) as? Int }
            // Asked of the very object that is about to be opened.
            let (vendorID, productID) = (number(kIOHIDVendorIDKey), number(kIOHIDProductIDKey))
            guard WirelessTarget.mayOpen(vendorID: vendorID, productID: productID, isReadable: info.isReadable, for: purpose) else {
                throw .notAllowed
            }
            let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
            guard result == kIOReturnSuccess else { throw .refused(result) }
            self.device = device
            self.onReport = onReport
            receiver = ReceiverCapability(vendorID: vendorID, productID: productID)
            bluetooth = BluetoothCapability(vendorID: vendorID, productID: productID)
            var id: UInt64 = 0
            entryID = IORegistryEntryGetRegistryEntryID(service.entry, &id) == KERN_SUCCESS ? id : nil
            loggable = info.loggable
            identity = info.identity
            buffer = .allocate(capacity: max(info.maxInputReportSize ?? 0, 64))
            buffer.initialize(repeating: 0)
        }

        deinit { buffer.deallocate() }

        /// Reports arrive while `loop` runs in `mode`. Every start needs a `close` before this object
        /// goes away: the system holds a pointer to it.
        func start(on loop: CFRunLoop, mode: CFRunLoopMode) {
            IOHIDDeviceRegisterInputReportCallback(device, buffer.baseAddress!, buffer.count, { context, _, _, _, id, report, length in
                guard let context else { return }
                Unmanaged<Device>.fromOpaque(context).takeUnretainedValue()
                    .receive(UnsafeBufferPointer(start: report, count: length), id: id)
            }, Unmanaged.passUnretained(self).toOpaque())
            IOHIDDeviceScheduleWithRunLoop(device, loop, mode.rawValue)
            schedule = (loop, mode)
        }

        /// One of the three transfers to a wireless device in the package: a request to read.
        func send(_ read: WirelessRead) -> Int32 {
            let frame = WirelessFrame.request(read)
            return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(WirelessFrame.reportNumber), frame, frame.count)
        }

        /// Another: a packet of a config write, and only to a device that proved to be the receiver
        /// when it was opened.
        func send(_ packet: ReceiverPacket) -> Int32 {
            guard receiver != nil else { return kIOReturnNotPermitted }
            return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(WirelessFrame.reportNumber), packet.frame, packet.frame.count)
        }

        /// The last: the same over Bluetooth, for what `BluetoothOrder` lists, and only to a device that proved to be
        /// the keyboard itself.
        func send(_ packet: BluetoothPacket) -> Int32 {
            guard bluetooth != nil else { return kIOReturnNotPermitted }
            return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(WirelessFrame.reportNumber), packet.frame, packet.frame.count)
        }

        @discardableResult
        func close() -> Int32 {
            if let schedule { IOHIDDeviceUnscheduleFromRunLoop(device, schedule.loop, schedule.mode.rawValue) }
            schedule = nil
            return IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }

        /// The bytes stay in the buffer the system fills, unless the filter makes a copy.
        private func receive(_ report: UnsafeBufferPointer<UInt8>, id: UInt32) {
            onReport(VendorReportFilter.bytesToKeep(of: report, id: id, loggable: loggable).map(Report.vendor) ?? .other(id: id))
        }
    }
}

/// What `WirelessMonitor` works with in the running app.
struct SystemWirelessLink: WirelessLink {
    func presence() -> WirelessPresence {
        WirelessPresence(
            isWired: WirelessHID.wiredServiceCount() > 0, isBluetooth: !services(WirelessTarget.bluetoothProductID).isEmpty,
            isReceiver: !services(WirelessTarget.receiverProductID).isEmpty)
    }

    func access() -> WirelessAccess { WirelessHID.access() }

    func requestAccess() -> Bool { WirelessHID.requestAccess() }

    func withChannel<T>(_ body: (WirelessChannel) -> T) -> Result<T, WirelessOpenFailure> {
        withDevice(WirelessTarget.bluetoothProductID) { body(Channel(device: $0, inbox: $1)) }
    }

    /// A device without the proof counts as none.
    func withReceiver<T>(_ body: (ReceiverChannel) -> T) -> Result<T, WirelessOpenFailure> {
        withDevice(WirelessTarget.receiverProductID) { device, inbox in
            device.receiver.map { body(Receiver(device: device, inbox: inbox, capability: $0)) }
        }.flatMap { $0.map(Result.success) ?? .failure(.noDevice) }
    }

    func withBluetoothWriter<T>(_ body: (BluetoothWriteChannel) -> T) -> Result<T, WirelessOpenFailure> {
        withDevice(WirelessTarget.bluetoothProductID) { device, inbox in
            device.bluetooth.map { body(Bluetooth(device: device, inbox: inbox, capability: $0)) }
        }.flatMap { $0.map(Result.success) ?? .failure(.noDevice) }
    }

    private func services(_ productID: UInt16) -> [WirelessHID.Service] {
        WirelessHID.services(vendorID: WirelessTarget.vendorID, productID: productID).found
    }

    /// Everything on the calling thread, whose run loop runs only while a reply is waited for. Of the
    /// receiver's two interfaces only the one that carries the vendor's report is readable.
    private func withDevice<T>(_ productID: UInt16, _ body: (WirelessHID.Device, Inbox) -> T) -> Result<T, WirelessOpenFailure> {
        guard access() == .granted else { return .failure(.notGranted) }
        for service in services(productID) {
            let info = WirelessHID.info(of: service).info
            guard info.isReadable else { continue }
            let inbox = Inbox()
            do {
                let device = try WirelessHID.Device(service, info: info, for: .liveReader) { [unowned inbox] in
                    if case .vendor(let bytes) = $0 { inbox.received.append(bytes) }
                }
                device.start(on: CFRunLoopGetCurrent(), mode: Channel.mode)
                defer { device.close() }
                return .success(body(device, inbox))
            } catch {
                if case .refused(let code) = error { return .failure(.refused(code)) }
            }
        }
        return .failure(.noDevice)
    }

    /// Reports that passed the filter and were not looked at yet.
    private final class Inbox { var received: [[UInt8]] = [] }

    private class Channel: WirelessChannel {
        /// A mode of its own, so that waiting runs nothing else.
        static let mode = CFRunLoopMode("local.hi75c.pro.wireless" as CFString)

        fileprivate let device: WirelessHID.Device
        private let inbox: Inbox
        var connectionID: UInt64? { device.entryID }

        init(device: WirelessHID.Device, inbox: Inbox) {
            self.device = device
            self.inbox = inbox
        }

        func send(_ read: WirelessRead) -> Int32 { device.send(read) }

        func nextReport(within seconds: TimeInterval) -> [UInt8]? {
            let end = ProcessInfo.processInfo.systemUptime + seconds
            while inbox.received.isEmpty {
                let left = end - ProcessInfo.processInfo.systemUptime
                guard left > 0 else { return nil }
                // `finished`: the device has gone, and its source with it.
                if CFRunLoopRunInMode(Self.mode, left, true) == .finished { Thread.sleep(forTimeInterval: min(left, 0.05)) }
            }
            return inbox.received.removeFirst()
        }
    }

    private final class Receiver: Channel, ReceiverChannel {
        let capability: ReceiverCapability

        init(device: WirelessHID.Device, inbox: Inbox, capability: ReceiverCapability) {
            self.capability = capability
            super.init(device: device, inbox: inbox)
        }

        func send(_ packet: ReceiverPacket) -> Int32 { device.send(packet) }
    }

    private final class Bluetooth: Channel, BluetoothWriteChannel {
        let capability: BluetoothCapability
        var keyboard: String? { device.identity }

        init(device: WirelessHID.Device, inbox: Inbox, capability: BluetoothCapability) {
            self.capability = capability
            super.init(device: device, inbox: inbox)
        }

        func send(_ packet: BluetoothPacket) -> Int32 { device.send(packet) }
    }
}
