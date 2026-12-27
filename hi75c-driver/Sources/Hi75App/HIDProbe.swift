import AppKit
import Hi75AppSupport
import Hi75Core

/// `--hid-probe`: finds out what macOS lets this app read from the keyboard over Bluetooth or
/// through the 2.4G receiver. It lives in the app because the Input Monitoring permission is
/// given to the app. The wired keyboard is looked up in the I/O registry and never opened.
///
/// Everything that touches a device goes through `WirelessHID`.
@MainActor
final class HIDProbe {
    /// On top of the listening time: the longest wait for a reply, and slow calls to the system.
    private static let extraSeconds = 13

    private struct Found {
        let service: WirelessHID.Service
        let info: WirelessDeviceInfo
    }

    /// An open device, and what it has sent so far.
    private final class Listener {
        let device: WirelessHID.Device
        var kept: [(frame: HIDProbeReport.Frame, bytes: [UInt8])] = []

        init(_ device: WirelessHID.Device) { self.device = device }
    }

    private let options: LaunchOptions.HIDProbe
    private let recorder: HIDProbeRecorder
    private var found: [Found] = []
    private var listeners: [Int: Listener] = [:]

    init(options: LaunchOptions.HIDProbe) {
        self.options = options
        var report = HIDProbeReport(listenSeconds: options.listenSeconds)
        report.appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        report.startedAt = Date().ISO8601Format()
        report.request.name = options.request?.name
        recorder = HIDProbeRecorder(directory: options.outputDirectory, report: report)
    }

    func start() {
        recorder.log("probe started, listening for \(options.listenSeconds) s, request: \(options.request?.name ?? "none")")
        save()
        // Not on the main thread, which may be waiting for the system.
        let limit = options.listenSeconds + Self.extraSeconds
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(limit)) { [recorder] in
            recorder.log("timed out after \(limit) s")
            recorder.update { $0.outcome = "timed_out" }
            try? recorder.save()
            _exit(1)
        }
        Task {
            await run()
            recorder.update { $0.outcome = "finished" }
            recorder.log("finished")
            exit(save() ? 0 : 1)
        }
    }

    /// The devices are listed between the check and the request for access: listing needs no
    /// permission, and this way it is done even if the request does not come back.
    private func run() async {
        let before = WirelessHID.access()
        recorder.update { $0.access.checkBefore = before.name }
        recorder.log("Input Monitoring check: \(before.name)")
        enumerate()
        save()
        guard requestAccessIfNeeded(before) else {
            let reason = "no Input Monitoring permission"
            recorder.update { $0.listen = "not run: \(reason)" }
            recorder.log("not listening: \(reason)")
            return skipRequest(reason)
        }
        save()
        await listen()
        save()
        await sendRequest()
        close()
    }

    // MARK: Step 1, access

    private func requestAccessIfNeeded(_ before: WirelessAccess) -> Bool {
        var final = before
        if before != .granted {
            recorder.update { $0.access.requestWasCalled = true }
            recorder.log("asking macOS for Input Monitoring")
            save()
            let answer = WirelessHID.requestAccess()
            final = WirelessHID.access()
            recorder.update {
                $0.access.requestReturned = answer
                $0.access.checkAfterRequest = final.name
            }
            recorder.log("request returned \(answer), check now: \(final.name)")
        }
        recorder.update { $0.access.result = final.name }
        return final == .granted
    }

    // MARK: Step 2, what is there; properties from the I/O registry only

    private func enumerate() {
        let wiredCount = WirelessHID.wiredServiceCount()
        let (code, services) = WirelessHID.services(vendorID: WirelessTarget.vendorID)
        let status = HIDProbeReport.Status(code)
        recorder.update {
            $0.wiredDeviceIsPresent = wiredCount > 0
            $0.enumeration = status
        }
        recorder.log("wired keyboard: \(wiredCount) HID services (looked up only)")
        recorder.log("wireless vendor id: \(services.count) HID services, \(status.name)")
        for service in services { describe(service) }
    }

    private func describe(_ service: WirelessHID.Service) {
        let (code, info) = WirelessHID.info(of: service)
        let status = HIDProbeReport.Status(code)
        var device = HIDProbeReport.Device()
        device.product = info.product
        device.transport = info.transport
        device.vendorID = info.vendorID.map(HIDProbeReport.word)
        device.productID = info.productID.map(HIDProbeReport.word)
        device.primaryUsage = .init(page: info.primaryUsage.page, usage: info.primaryUsage.usage)
        device.usagePairs = info.usagePairs.compactMap { .init(page: $0.page, usage: $0.usage) }
        device.maxInputReportSize = info.maxInputReportSize
        device.maxOutputReportSize = info.maxOutputReportSize
        device.maxFeatureReportSize = info.maxFeatureReportSize
        device.reportDescriptor = info.descriptor.map(Hex.string)
        device.reports = info.fields.map { HIDProbeReport.Report.summary(of: $0, withSizes: true) }
        device.systemReports = info.systemFields.map { HIDProbeReport.Report.summary(of: $0, withSizes: false) }
        if code != 0 { device.notes.append("the properties could not be read: \(status.name)") }
        if info.fields == nil { device.notes.append("the report descriptor is missing or could not be understood") }
        if let problem = HIDReportLayout.problem(inSystemFields: info.systemFields) { device.notes.append(problem) }
        device.loggableInputReports = info.loggable.sorted().map(Hex.byte)
        if info.loggable.isEmpty { device.notes.append("no input report is known to be purely vendor-defined: no bytes are kept, only counts") }

        found.append(Found(service: service, info: info))
        recorder.log("device \(found.count - 1): \(device.product ?? "no name"), \(device.transport ?? "no transport"), "
            + "\(device.vendorID ?? "?"):\(device.productID ?? "?"), descriptor of \(info.descriptor?.count ?? 0) bytes")
        for report in device.reports ?? [] {
            recorder.log("  \(report.kind.rawValue) report \(report.id): \(report.bytes ?? 0) bytes, usage pages \(report.usagePages.joined(separator: " "))")
        }
        recorder.log("  bytes are kept for input reports: \(device.loggableInputReports.isEmpty ? "none" : device.loggableInputReports.joined(separator: " "))")
        for note in device.notes { recorder.log("  note: \(note)") }
        recorder.update { $0.devices.append(device) }
    }

    // MARK: Step 3, listen

    private func listen() async {
        for (index, item) in found.enumerated() { open(item, index) }
        guard !listeners.isEmpty else {
            let reason = found.isEmpty ? "no wireless device" : "no device could be opened"
            recorder.update { $0.listen = "not run: \(reason)" }
            return recorder.log("not listening: \(reason)")
        }
        recorder.log("listening")
        try? await Task.sleep(for: .seconds(options.listenSeconds))
        recorder.update { $0.listen = "listened for \(options.listenSeconds) s to \(listeners.count) of \(found.count) devices" }
        recorder.log("listening time is over")
    }

    private func open(_ item: Found, _ index: Int) {
        func skipped(_ note: String) {
            recorder.update { $0.devices[index].notes.append(note) }
            recorder.log("device \(index): \(note)")
        }
        func opened(_ code: Int32) {
            let status = HIDProbeReport.Status(code)
            recorder.update { $0.devices[index].open = status }
            recorder.log("device \(index): open \(status.code) \(status.name)")
        }
        do {
            let device = try WirelessHID.Device(item.service, info: item.info, for: .probe) { [weak self] report in
                MainActor.assumeIsolated { self?.receive(report, index) } // scheduled on the main run loop below
            }
            opened(0)
            listeners[index] = Listener(device) // stays until the process ends: the system holds a pointer to it
            device.start(on: CFRunLoopGetMain(), mode: .commonModes)
        } catch {
            switch error {
            case .notCreated: skipped("IOHIDDeviceCreate failed")
            case .notAllowed: skipped("not opened: wrong vendor id")
            case .refused(let code): opened(code)
            }
        }
    }

    private func receive(_ report: WirelessHID.Report, _ index: Int) {
        switch report {
        case .other(let id):
            recorder.update { $0.devices[index].countedOnly[String(format: "0x%02X", id), default: 0] += 1 }
        case .vendor(let bytes):
            let frame = HIDProbeReport.Frame(seconds: recorder.seconds, bytes: bytes)
            listeners[index]?.kept.append((frame, bytes))
            recorder.update { $0.devices[index].vendorFrames.append(frame) }
            recorder.log("device \(index): vendor report \(frame.bytes)")
        }
    }

    private func close() {
        for (index, listener) in listeners.sorted(by: { $0.key < $1.key }) {
            let status = HIDProbeReport.Status(listener.device.close())
            recorder.update { $0.devices[index].close = status }
            let device = recorder.report.devices[index]
            let counts = device.countedOnly.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
            recorder.log("device \(index): closed \(status.name), \(device.vendorFrames.count) vendor reports kept, "
                + "counted only: \(counts.isEmpty ? "none" : counts.joined(separator: ", "))")
        }
    }

    // MARK: Step 4, one read request

    private func skipRequest(_ reason: String) {
        guard options.request != nil else { return }
        recorder.update {
            $0.request.status = "not_run"
            $0.request.reason = reason
        }
        recorder.log("request not sent: \(reason)")
    }

    private func sendRequest() async {
        guard let read = options.request else { return }
        guard !listeners.isEmpty else { return skipRequest("no open wireless device") }
        // Bluetooth is what this is about; the receiver only if there is nothing else.
        let suitable = listeners.keys.sorted().filter { found[$0].info.canCarryRequest }
        guard let index = suitable.first(where: { found[$0].info.productID == Int(WirelessTarget.bluetoothProductID) }) ?? suitable.first,
            let listener = listeners[index]
        else { return skipRequest("no open device has a vendor-defined output report 0x13 of 19 bytes") }

        let frame = WirelessFrame.request(read)
        recorder.update {
            $0.request.status = "sending"
            $0.request.deviceIndex = index
            $0.request.bytesSent = Hex.string(frame)
            $0.request.bufferLength = frame.count
            $0.request.reportIDArgument = Hex.byte(WirelessFrame.reportNumber)
            $0.request.isReportIDInBuffer = true
            $0.request.whyReportIDInBuffer = "IOHIDDevice.h on IOHIDDeviceSetReport: if the device supports multiple "
                + "reports, the id should also be set in the first byte of the report"
        }
        recorder.log("sending \(read.name) to device \(index), \(frame.count) bytes with the report id first: \(Hex.string(frame))")
        save()
        let sentAt = recorder.seconds
        // Once, whatever comes back.
        let status = HIDProbeReport.Status(listener.device.send(read))
        let duration = recorder.seconds - sentAt
        recorder.update {
            $0.request.status = "sent"
            $0.request.result = status
            $0.request.secondsToSend = duration
        }
        recorder.log("IOHIDDeviceSetReport returned \(status.code) \(status.name)")
        save()
        try? await Task.sleep(for: .seconds(read.replySeconds))

        let replies = listener.kept.filter { $0.frame.seconds >= sentAt }
        let reply = WirelessReply(frames: replies.map(\.bytes), to: read)
        recorder.update {
            $0.request.replyFrames = replies.map(\.frame)
            $0.request.reply = reply
        }
        recorder.log("\(replies.count) vendor reports in \(read.replySeconds) s, \(reply.matchingPackets) of them in the expected shape")
        if let problem = reply.problem { recorder.log("reply: \(problem)") }
        if let payload = reply.payload { recorder.log("payload of \(reply.payloadLength ?? 0) bytes: \(payload)") }
        if let isComplete = reply.endsWith5AA5, let effect = reply.cfg10, let mode = reply.cfg27 {
            recorder.log("config: ends in 5A A5: \(isComplete), cfg[10] = \(effect), cfg[27] = \(mode)")
        }
        if let percent = reply.batteryPercent, let isCharging = reply.isCharging {
            recorder.log("battery: \(percent) %, charging: \(isCharging)")
        }
    }

    @discardableResult
    private func save() -> Bool {
        do {
            try recorder.save()
            return true
        } catch {
            try? ConsoleOutput.write("cannot write the report: \(error)", to: .standardError)
            return false
        }
    }
}
