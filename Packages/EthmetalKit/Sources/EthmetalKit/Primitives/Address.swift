import Foundation

/// A 20-byte EVM address.
public struct Address: Hashable, Sendable {
    public let bytes: Data

    public init?(bytes: Data) {
        guard bytes.count == 20 else { return nil }
        self.bytes = Data(bytes)
    }

    /// Why text isn't usable as an address.
    public enum ParseError: Error, Hashable, Sendable {
        case notAnAddress
        /// Forty hex digits in mixed case whose EIP-55 checksum is wrong, so there's probably a typo.
        case badChecksum
    }

    /// Parses `0x` and 40 hex digits. Mixed case must carry a valid EIP-55 checksum; all lowercase
    /// or all uppercase has none to check.
    public init(parsing text: String) throws(ParseError) {
        guard text.utf8.count == 42, text.hasPrefix("0x"), let bytes = Data(hexString: text) else { throw .notAnAddress }
        self.bytes = bytes
        let body = text.dropFirst(2)
        let isSingleCase = body == body.lowercased() || body == body.uppercased()
        guard isSingleCase || checksummed == text else { throw .badChecksum }
    }

    /// For addresses written in the source or in the bundled list.
    init(literal text: String) {
        guard let bytes = Data(hexString: text), bytes.count == 20 else { preconditionFailure("Bad address literal \(text)") }
        self.bytes = bytes
    }

    public var lowercased: String { bytes.hex }

    /// The EIP-55 mixed-case form, the one to show and copy.
    public var checksummed: String {
        let digits = Array(lowercased.utf8.dropFirst(2))
        let hash = keccak256(Data(digits))
        var text = [UInt8]("0x".utf8)
        for (index, digit) in digits.enumerated() {
            let nibble = index.isMultiple(of: 2) ? hash[index / 2] >> 4 : hash[index / 2] & 15
            let isLetter = digit >= UInt8(ascii: "a")
            text.append(isLetter && nibble >= 8 ? digit - 32 : digit)
        }
        return String(decoding: text, as: UTF8.self)
    }

    public static let zero = Address(literal: "0x0000000000000000000000000000000000000000")
}

extension Address: CustomStringConvertible {
    public var description: String { checksummed }
}

extension Address: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        do {
            self = try Address(parsing: text)
        } catch {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an address: \(text)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(checksummed)
    }
}
