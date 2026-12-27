import XCTest

@testable import Hi75Core

final class ProtocolTests: XCTestCase {
    private func assertBadReply(_ raw: [UInt8], for cmd: ReadCommand, line: UInt = #line) {
        XCTAssertThrowsError(try ReplyParser.payload(of: raw, for: cmd), line: line) { error in
            guard case Hi75Error.badReply(cmd, _, let head) = error else { return XCTFail("\(error)", line: line) }
            XCTAssertEqual(head, Array(raw.prefix(16)), line: line)
        }
    }

    func testPayloadIsExtracted() throws {
        let config = Fixture.config([0: 0x11])
        XCTAssertEqual(try ReplyParser.payload(of: Fixture.reply(.config, config.bytes), for: .config), config.bytes)
        XCTAssertEqual(
            try ReplyParser.payload(of: Fixture.reply(.palette, Fixture.palette), for: .palette), Fixture.palette)
    }

    func testReplyWithoutReportIDIsAccepted() throws {
        let raw = Array(Fixture.reply(.palette, Fixture.palette).dropFirst())
        XCTAssertEqual(try ReplyParser.payload(of: raw, for: .palette), Fixture.palette)
    }

    func testBadRepliesAreErrors() {
        let good = Fixture.reply(.config, Fixture.config().bytes)
        assertBadReply([], for: .config)
        assertBadReply([UInt8](repeating: 0, count: 520), for: .config)
        assertBadReply(Array(good.prefix(135)), for: .config)
        assertBadReply(good, for: .palette)
        var wrongSub = Fixture.modelReply
        wrongSub[2] = 0
        assertBadReply(wrongSub, for: .model)
    }

    func testBadReplyMessageShowsFirst16BytesInHex() {
        let error = Hi75Error.badReply(.config, reason: Strings.emptyReply, head: Array(0..<16))
        XCTAssertTrue(error.vi.contains("00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F"))
    }

    func testModelGate() throws {
        XCTAssertEqual(try Session.open(MockTransport()).modelID, 0xA3)
        let other = MockTransport()
        other.modelReply[13] = 0xA2
        XCTAssertThrowsError(try Session.open(other)) { XCTAssertEqual($0 as? Hi75Error, .wrongModel(0xA2)) }
        XCTAssertEqual(other.commands, [.model])
    }

    func testSlotOffsets() {
        XCTAssertEqual(SlotHypothesis.a.slotOffset(effect: 1), 58)
        XCTAssertEqual(SlotHypothesis.b.slotOffset(effect: 1), 64)
        XCTAssertEqual(SlotHypothesis.a.slotOffset(effect: 32), 120)
        XCTAssertEqual(SlotHypothesis.b.slotOffset(effect: 31), 124)
        XCTAssertNil(SlotHypothesis.b.slotOffset(effect: 32), "would read the trailer")
        for effect in UInt8.min...UInt8.max {
            for hypothesis in SlotHypothesis.allCases {
                guard let slot = hypothesis.slotOffset(effect: effect) else { continue }
                XCTAssertTrue((1...32).contains(effect))
                XCTAssertEqual(hypothesis.effect(at: slot), Int(effect))
                XCTAssertEqual(hypothesis.effect(at: slot + 1), Int(effect))
            }
            // Must not trap for any effect id the keyboard might report.
            XCTAssertEqual(Annotator.fields(of: Fixture.config(effect: effect)).count, 8)
        }
    }
}
