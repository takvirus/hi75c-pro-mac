import CLibUSB
import Foundation
import Hi75Core

/// Talks to the wired keyboard with raw control transfers on the device handle. It never
/// claims an interface or detaches the system driver, so the keyboard keeps typing.
///
/// SAFETY: the outgoing buffer is built inside `send` from a typed `Request`. Do not add a
/// parameter that lets a caller supply bytes.
public final class LibUSBTransport: Transport {
    private enum Request {
        case read(ReadCommand)
        case writeConfig(ValidatedConfig)
        case writePalette(ValidatedPalette)

        var frame: [UInt8] {
            switch self {
            case .read(let cmd): return FrameBuilder.readFrame(cmd)
            case .writeConfig(let block): return FrameBuilder.configWriteFrame(block)
            case .writePalette(let palette): return FrameBuilder.paletteWriteFrame(palette)
            }
        }

        var description: LocalizedText {
            switch self {
            case .read: return Strings.sendingReadRequest
            case .writeConfig: return Strings.writingConfig
            case .writePalette: return Strings.writingPalette
            }
        }
    }

    private static let reportValue: UInt16 = 0x0306 // feature report, id 6
    private static let interface: UInt16 = 1
    private static let timeoutMilliseconds: UInt32 = 1500
    private static let settleTime: TimeInterval = 0.030

    private let context: USBContext // must outlive `handle`
    private let handle: OpaquePointer

    /// Internal on purpose: other modules get the keyboard from `SystemKeyboard`, behind the lock.
    init() throws {
        let context = try USBContext()
        handle = try context.withDevices { devices in
            guard let match = devices.first(where: { $0.id == .wired }) else { throw Hi75Error.deviceNotFound }
            var handle: OpaquePointer?
            let status = libusb_open(match.device, &handle)
            guard status == 0, let handle else { throw usbError(status, during: Strings.openingKeyboard) }
            return handle
        }
        self.context = context
    }

    deinit { libusb_close(handle) }

    public func read(_ cmd: ReadCommand) throws -> [UInt8] {
        try send(.read(cmd))
        Thread.sleep(forTimeInterval: Self.settleTime)
        return try receiveReply()
    }

    public func writeConfig(_ block: ValidatedConfig) throws { try send(.writeConfig(block)) }

    public func writePalette(_ palette: ValidatedPalette) throws { try send(.writePalette(palette)) }

    /// SET_REPORT.
    private func send(_ request: Request) throws {
        var frame = request.frame
        let sent = libusb_control_transfer(
            handle, 0x21, 0x09, Self.reportValue, Self.interface,
            &frame, UInt16(frame.count), Self.timeoutMilliseconds)
        guard sent >= 0 else { throw usbError(sent, during: request.description) }
        guard sent == frame.count else {
            throw Hi75Error.usb(operation: request.description, code: Strings.sentOnly(Int(sent), of: frame.count))
        }
    }

    /// GET_REPORT.
    private func receiveReply() throws -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: FrameBuilder.frameLength)
        let received = libusb_control_transfer(
            handle, 0xA1, 0x01, Self.reportValue, Self.interface,
            &buffer, UInt16(buffer.count), Self.timeoutMilliseconds)
        guard received >= 0 else { throw usbError(received, during: Strings.receivingReply) }
        return Array(buffer.prefix(Int(received)))
    }
}
