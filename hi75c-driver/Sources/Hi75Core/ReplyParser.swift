/// Validates a raw reply and extracts its data. A reply that does not check out is an
/// error; it is never replaced by a zero-filled buffer.
public enum ReplyParser {
    public static func payload(of raw: [UInt8], for cmd: ReadCommand) throws -> [UInt8] {
        let head = Array(raw.prefix(16))
        guard let first = raw.first else {
            throw Hi75Error.badReply(cmd, reason: Strings.emptyReply, head: head)
        }
        // Some stacks drop the report id, which shifts everything by one byte.
        let wire = first == cmd.rawValue ? [FrameBuilder.reportID] + raw : raw

        guard wire[0] == FrameBuilder.reportID else {
            throw Hi75Error.badReply(cmd, reason: Strings.wrongReportID, head: head)
        }
        let expected = FrameBuilder.headerLength + FrameBuilder.payloadLength(cmd)
        guard wire.count >= expected else {
            throw Hi75Error.badReply(
                cmd, reason: Strings.shortReply(wire.count, needed: expected), head: head)
        }
        guard wire[1] == cmd.rawValue, wire[2] == FrameBuilder.parameters(cmd).sub else {
            throw Hi75Error.badReply(cmd, reason: Strings.replyToAnother, head: head)
        }
        return Array(wire[FrameBuilder.headerLength..<expected])
    }
}
