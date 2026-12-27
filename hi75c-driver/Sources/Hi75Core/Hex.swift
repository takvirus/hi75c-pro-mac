import CryptoKit
import Foundation

public enum Hex {
    public static func byte(_ value: UInt8) -> String { String(format: "0x%02X", value) }

    public static func string(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// Lowercase without separators, as used in the JSON API.
    static func compact(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// The inverse of `compact`; nil unless the text is nothing but hex digit pairs.
    static func parse(_ text: String) -> [UInt8]? {
        let digits = Array(text.utf8)
        guard digits.count.isMultiple(of: 2),
            digits.allSatisfy({ Character(UnicodeScalar($0)).isHexDigit })
        else { return nil }
        return stride(from: 0, to: digits.count, by: 2).compactMap {
            UInt8(String(decoding: digits[$0...($0 + 1)], as: UTF8.self), radix: 16)
        }
    }

    static func sha256(_ bytes: some Sequence<UInt8>) -> String { compact(SHA256.hash(data: Data(bytes))) }

    /// 16 bytes per line, each prefixed with its decimal and hex offset.
    static func dump(_ bytes: [UInt8]) -> [String] {
        stride(from: 0, to: bytes.count, by: 16).map { start in
            let row = bytes[start..<min(start + 16, bytes.count)]
            return String(format: "%3d (0x%02X)  ", start, start) + string(row)
        }
    }
}
