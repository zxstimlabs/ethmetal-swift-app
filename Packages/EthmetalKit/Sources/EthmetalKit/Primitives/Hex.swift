import BigInt
internal import CryptoSwift
import Foundation

extension Data {
    /// Parses hex with or without a `0x` prefix. An odd digit count is left-padded, since JSON-RPC
    /// quantities drop leading zeros. It isn't called `init(hex:)` because CryptoSwift has one, which
    /// takes anything and pads on the right, and Swift would pick that one.
    public init?(hexString: String) {
        var digits = Substring(hexString)
        if digits.hasPrefix("0x") || digits.hasPrefix("0X") { digits = digits.dropFirst(2) }
        var bytes = [UInt8]()
        bytes.reserveCapacity((digits.utf8.count + 1) / 2)
        var high: UInt8? = digits.utf8.count.isMultiple(of: 2) ? nil : 0
        for character in digits.utf8 {
            let nibble: UInt8
            switch character {
            case UInt8(ascii: "0") ... UInt8(ascii: "9"): nibble = character - UInt8(ascii: "0")
            case UInt8(ascii: "a") ... UInt8(ascii: "f"): nibble = character - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A") ... UInt8(ascii: "F"): nibble = character - UInt8(ascii: "A") + 10
            default: return nil
            }
            if let first = high {
                bytes.append(first << 4 | nibble)
                high = nil
            } else {
                high = nibble
            }
        }
        self.init(bytes)
    }

    /// Lowercase hex with a `0x` prefix.
    public var hex: String {
        let digits = Array("0123456789abcdef".utf8)
        var text = [UInt8]("0x".utf8)
        text.reserveCapacity(2 + count * 2)
        for byte in self {
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 15)])
        }
        return String(decoding: text, as: UTF8.self)
    }

    /// Left-padded with zeros to `size` bytes. Longer data is returned as it is.
    func leftPadded(to size: Int) -> Data {
        count >= size ? self : Data(count: size - count) + self
    }
}

extension BigUInt {
    /// A JSON-RPC quantity: `0x`-prefixed hex.
    public init?(quantity: String) {
        guard quantity.hasPrefix("0x"), quantity.count > 2 else { return nil }
        self.init(quantity.dropFirst(2), radix: 16)
    }

    public var quantity: String { "0x" + String(self, radix: 16) }

    /// A 32-byte big-endian word.
    var word: Data { serialize().leftPadded(to: 32) }
}

/// Ethereum's Keccak-256 (the original padding, not NIST's SHA3-256), from CryptoSwift.
func keccak256(_ data: Data) -> Data {
    Data(SHA3(variant: .keccak256).calculate(for: Array(data)))
}

func keccak256(_ text: String) -> Data {
    keccak256(Data(text.utf8))
}
