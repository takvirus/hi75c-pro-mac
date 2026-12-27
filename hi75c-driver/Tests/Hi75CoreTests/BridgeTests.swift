import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

final class BridgeTests: XCTestCase {
    private var folder: TemporaryFolder!
    private var keyboard: MockKeyboard!
    private let page = BridgeSender(isMainFrame: true, scheme: "hi75", host: "app", port: 0)

    override func setUpWithError() throws {
        folder = try TemporaryFolder()
        keyboard = MockKeyboard()
    }

    private func service(_ access: BridgeService.Access = .full, openError: Hi75Error? = nil) -> BridgeService {
        BridgeService(
            controller: Controller(
                openTransport: { [keyboard] in
                    if let openError { throw openError }
                    return keyboard!
                },
                listDevices: { [.wired] }, supportDirectory: folder.url, sleep: { _ in }),
            access: access, wireless: nil, language: LanguageSetting(.vi, store: nil) { _ in },
            setup: SetupSetting(SetupProgress(), store: nil), openSettings: {}, reopen: { XCTFail("nobody asked for that") })
    }

    private final class Box: @unchecked Sendable { var replies: [BridgeService.Reply] = [] }

    private func send(_ body: Any, from sender: BridgeSender? = nil, to service: BridgeService) -> BridgeService.Reply {
        let box = Box()
        let done = expectation(description: "reply")
        service.submit(body, from: sender ?? page) {
            box.replies.append($0)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return box.replies[0]
    }

    private func code(_ reply: BridgeService.Reply) -> String? {
        if case .failure(let failure) = reply { return failure.code } else { return nil }
    }

    // MARK: Who and what

    func testMessagesFromAnywhereElseNeverReachTheKeyboard() {
        let service = service()
        let strangers = [
            BridgeSender(isMainFrame: false, scheme: "hi75", host: "app", port: 0), // the shortcuts page
            BridgeSender(isMainFrame: true, scheme: "https", host: "app", port: 0),
            BridgeSender(isMainFrame: true, scheme: "hi75", host: "evil", port: 0),
            BridgeSender(isMainFrame: true, scheme: "hi75", host: "app", port: 80),
            BridgeSender(isMainFrame: true, scheme: "file", host: "", port: 0),
            BridgeSender(isMainFrame: true, scheme: "", host: "", port: 0),
        ]
        for sender in strangers {
            XCTAssertEqual(code(send(["method": "readState"], from: sender, to: service)), "untrusted_sender", "\(sender)")
        }
        XCTAssertEqual(keyboard.transferCount, 0)
        XCTAssertNil(code(send(["method": "readState"], to: service))) // control
        XCTAssertGreaterThan(keyboard.transferCount, 0)
    }

    func testMalformedAndUnknownMessagesNeverReachTheKeyboard() {
        let service = service()
        let malformed: [Any] = [
            "status", 5, NSNull(), ["status"], [:] as [String: Any], ["params": [:] as [String: Any]],
            ["method": 5], ["method": NSNull()], ["method": ["status"]],
            ["method": "status", "params": "{}"], ["method": "status", "params": [1]],
            ["method": "status", "params": NSNull()], ["method": "status", "extra": 1] as [String: Any],
            ["method": "status", "params": ["at": Date()]] as [String: Any], // WebKit can send these
            ["method": "status", "params": ["n": Double.nan]] as [String: Any],
            ["method": "status", "params": ["unknown": 1]] as [String: Any],
            ["method": "restoreBackup"], ["method": "setLighting", "params": ["effectId": "5"]] as [String: Any],
        ]
        for body in malformed { XCTAssertEqual(code(send(body, to: service)), "invalid_params", "\(body)") }
        for method in ["", "Status", "status ", "handle", "write", "writeConfig", "__proto__"] {
            XCTAssertEqual(code(send(["method": method], to: service)), "unknown_method", method)
        }
        XCTAssertEqual(keyboard.transferCount, 0)
    }

    func testRepliesAreTheControllersJSON() throws {
        guard case .success(let json) = send(["method": "status", "params": [:] as [String: Any]], to: service()) else {
            return XCTFail("status failed")
        }
        let status = try JSONDecoder().decode(StatusReply.self, from: Data(json.utf8))
        XCTAssertEqual(status.model, "A3")
        // Whole numbers arrive from JavaScript as doubles.
        let body: [String: Any] = ["method": "setLighting", "params": ["effectId": NSNumber(value: 5.0)]]
        XCTAssertEqual(code(send(body, to: service())), "not_calibrated")
    }

    /// `--smoke` must not be able to write. Goes through every method there is.
    func testReadOnlyAccessRefusesEverythingNotListed() {
        let service = service(.readOnly)
        var permitted: [String] = []
        for method in Controller.Method.allCases {
            let reply = send(["method": method.rawValue], to: service)
            if code(reply) == "read_only" { continue }
            permitted.append(method.rawValue)
            XCTAssertNil(code(reply), method.rawValue)
        }
        XCTAssertEqual(permitted.sorted(), ["listBackups", "readState", "status"])
        XCTAssertGreaterThan(keyboard.transferCount, 0) // control
        XCTAssertEqual(keyboard.writes, [])
        XCTAssertEqual(keyboard.paletteWrites, [])
        XCTAssertEqual(code(send(["method": "khong_co"], to: service)), "read_only")
    }

    // MARK: Queue

    func testCallsRunOneAtATimeAwayFromTheMainThread() {
        let service = service()
        keyboard.transferDuration = 0.005
        let threads = Box()
        keyboard.onTransfer = { if Thread.isMainThread { threads.replies.append(.failure(.closing)) } }
        let done = expectation(description: "replies")
        done.expectedFulfillmentCount = 20
        DispatchQueue.concurrentPerform(iterations: 20) { [page] _ in
            service.submit(["method": "readState"], from: page) { _ in done.fulfill() }
        }
        wait(for: [done], timeout: 20)
        XCTAssertEqual(keyboard.transferCount, 41, "two each, and the palette once")
        XCTAssertEqual(keyboard.mostTransfersInFlight, 1)
        XCTAssertTrue(threads.replies.isEmpty, "a transfer ran on the main thread")
    }

    /// Quitting waits for what has been accepted, and accepts nothing more.
    func testClosingLetsAcceptedCallsFinish() {
        let service = service()
        keyboard.transferDuration = 0.1
        let log = Box()
        let done = expectation(description: "closed")
        service.submit(["method": "readState"], from: page) { log.replies.append($0) }
        service.close {
            XCTAssertEqual(log.replies.count, 1)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertNil(code(log.replies[0]))
        let transfers = keyboard.transferCount
        XCTAssertEqual(code(send(["method": "readState"], to: service)), "closing")
        XCTAssertEqual(keyboard.transferCount, transfers)
    }

    // MARK: Errors

    static let trial = LocalizedText(vi: "thử", en: "trial")

    /// One of each. The test below compares the names with the source, so a new case that is
    /// missing here goes red.
    static let everyError: [(error: Hi75Error, code: String)] = [
        (.deviceNotFound, "device_not_found"),
        (.wrongModel(0xB7), "wrong_model"),
        (.accessDenied, "access_denied"),
        (.busy, "busy"),
        (.usb(operation: trial, code: LocalizedText(verbatim: "LIBUSB_ERROR_IO")), "usb_error"),
        (.badReply(.config, reason: trial, head: [1]), "bad_reply"),
        (.badTrailer([0, 0]), "bad_trailer"),
        (.file(LocalizedText(vi: "thử \"dấu nháy\"\nxuống dòng", en: "trial \"quotes\"\nnew line")), "file_error"),
        (.inputClosed, "input_closed"),
        (.usage(trial), "usage"),
        (.notCalibrated, "not_calibrated"),
        (.outOfRange(field: Strings.speedField, value: 9, allowed: Array(0...4)), "out_of_range"),
        (.calibrationInconclusive(trial), "calibration_inconclusive"),
        (.effectNotAdjustable(19), "effect_not_adjustable"),
        (.selfTestNotApplicable(trial), "self_test_not_applicable"),
        (.selfTestFailed(trial), "self_test_failed"),
        (.editOutOfBounds([3]), "edit_out_of_bounds"),
        (.writeVerificationFailed(WriteFailure(restoredOriginal: true, differences: [], cause: nil, backupID: "x")), "write_verification_failed"),
        (.paletteInvalid(trial), "palette_invalid"),
        (.paletteEditOutOfBounds([3]), "palette_edit_out_of_bounds"),
        (.paletteVerificationFailed(WriteFailure(restoredOriginal: true, differences: [], cause: nil, backupID: "x")), "palette_verification_failed"),
        (.colourNotSelected(trial), "colour_not_selected"),
        (.backupNotFound("x"), "backup_not_found"),
        (.backupInvalid(trial), "backup_invalid"),
        (.unknownMethod("x"), "unknown_method"),
        (.invalidParams(trial), "invalid_params"),
    ]

    func testEveryErrorReachesThePageWithItsCodeAndMessage() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/Hi75Core/Hi75Error.swift")
        let declared = try String(contentsOf: source, encoding: .utf8).components(separatedBy: "public var exitCode")[0]
            .components(separatedBy: "\n").compactMap { line -> String? in
                let words = line.trimmingCharacters(in: .whitespaces)
                guard words.hasPrefix("case ") else { return nil }
                XCTAssertFalse(words.components(separatedBy: "(")[0].contains(","), "one case per line, please")
                return words.dropFirst(5).components(separatedBy: "(")[0]
            }
        func name(_ error: Hi75Error) -> String {
            Mirror(reflecting: error).children.first?.label ?? String(describing: error)
        }
        XCTAssertEqual(Self.everyError.map { name($0.error) }.sorted(), declared.sorted())
        XCTAssertEqual(Set(Self.everyError.map(\.code)).count, Self.everyError.count)

        for (error, code) in Self.everyError {
            // The whole way: thrown while opening the keyboard, returned as a rejection.
            guard case .failure(let failure) = send(["method": "readState"], to: service(openError: error)) else {
                XCTFail("\(error)")
                continue
            }
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(failure.json.utf8)) as? NSDictionary)
            XCTAssertEqual(object, ["code": code, "message": ["vi": error.text.vi, "en": error.text.en]] as NSDictionary)
        }
        XCTAssertEqual(BridgeFailure(CocoaError(.fileReadUnknown)).code, "unknown")
        XCTAssertFalse(BridgeFailure(CocoaError(.fileReadUnknown)).message.vi.isEmpty) // bridge.js needs one
    }
}
