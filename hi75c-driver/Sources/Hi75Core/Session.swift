/// A connection to a keyboard that has passed the model check. The initializer is private,
/// so config and palette cannot be read from a device that has not been identified.
public final class Session {
    public static let supportedModel: UInt8 = 0xA3
    /// The model id is wire byte 13, i.e. byte 5 of the reply data.
    private static let modelIndex = 13 - FrameBuilder.headerLength

    public let modelID: UInt8
    private let transport: Transport

    private init(transport: Transport, modelID: UInt8) {
        self.transport = transport
        self.modelID = modelID
    }

    public static func open(_ transport: Transport) throws -> Session {
        let data = try ReplyParser.payload(of: transport.read(.model), for: .model)
        let id = data[modelIndex]
        guard id == supportedModel else { throw Hi75Error.wrongModel(id) }
        return Session(transport: transport, modelID: id)
    }

    /// Reads the config without judging the trailer, so `probe` can show a bad block.
    func readConfigUnchecked() throws -> ConfigBlock {
        let data = try ReplyParser.payload(of: transport.read(.config), for: .config)
        guard let config = ConfigBlock(data) else {
            throw Hi75Error.badReply(.config, reason: Strings.configLength(data.count), head: Array(data.prefix(16)))
        }
        return config
    }

    public func readConfig() throws -> ConfigBlock {
        let config = try readConfigUnchecked()
        guard config.hasValidTrailer else { throw Hi75Error.badTrailer(config.tail) }
        return config
    }

    func readValidatedConfig() throws -> ValidatedConfig {
        let config = try readConfigUnchecked()
        guard let valid = ValidatedConfig(config) else { throw Hi75Error.badTrailer(config.tail) }
        return valid
    }

    public func readPalette() throws -> [UInt8] {
        try ReplyParser.payload(of: transport.read(.palette), for: .palette)
    }
}
