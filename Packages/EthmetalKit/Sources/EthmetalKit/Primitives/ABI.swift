import BigInt
import Foundation

/// The part of the Solidity ABI this app needs: function calls out, return data in. Return data comes
/// from an RPC server, so decoding checks every offset and length and never traps.
public enum ABI {
    public indirect enum Value: Hashable, Sendable {
        case uint(BigUInt)
        case int(BigInt)
        case address(Address)
        case bool(Bool)
        /// `bytes1` to `bytes32`.
        case fixed(Data)
        case bytes(Data)
        case string(String)
        case array([Value])
        case tuple([Value])
    }

    public indirect enum Kind: Hashable, Sendable {
        case uint(Int)
        case int(Int)
        case address
        case bool
        case fixed(Int)
        case bytes
        case string
        case array(Kind)
        case tuple([Kind])

        static let uint256 = Kind.uint(256)
    }

    public struct DecodingFailure: Error, Hashable, Sendable {
        let reason: String
    }

    /// The first four bytes of the signature's hash.
    static func selector(_ signature: String) -> Data {
        keccak256(signature).prefix(4)
    }

    static func call(_ selector: Data, _ arguments: [Value] = []) -> Data {
        selector + encode(arguments)
    }

    // MARK: - Encoding

    public static func encode(_ values: [Value]) -> Data {
        var head = Data()
        var tail = Data()
        let headSize = values.reduce(0) { $0 + headSize(of: $1) }
        for value in values {
            if isDynamic(value) {
                head += BigUInt(headSize + tail.count).word
                tail += body(of: value)
            } else {
                head += body(of: value)
            }
        }
        return head + tail
    }

    private static func isDynamic(_ value: Value) -> Bool {
        switch value {
        case .bytes, .string, .array: true
        case let .tuple(values): values.contains(where: isDynamic)
        default: false
        }
    }

    private static func headSize(of value: Value) -> Int {
        if case let .tuple(values) = value, !isDynamic(value) { return values.reduce(0) { $0 + headSize(of: $1) } }
        return 32
    }

    private static func body(of value: Value) -> Data {
        switch value {
        case let .uint(value): value.word
        case let .int(value): (value < 0 ? (BigInt(1) << 256) + value : value).magnitude.word
        case let .address(address): address.bytes.leftPadded(to: 32)
        case let .bool(value): BigUInt(value ? 1 : 0).word
        case let .fixed(data): data + Data(count: 32 - data.count)
        case let .bytes(data): BigUInt(data.count).word + padded(data)
        case let .string(text): body(of: .bytes(Data(text.utf8)))
        case let .array(values): BigUInt(values.count).word + encode(values)
        case let .tuple(values): encode(values)
        }
    }

    private static func padded(_ data: Data) -> Data {
        let remainder = data.count % 32
        return remainder == 0 ? data : data + Data(count: 32 - remainder)
    }

    // MARK: - Decoding

    public static func decode(_ kinds: [Kind], from data: Data) throws(DecodingFailure) -> [Value] {
        var decoder = Decoder(data: Array(data))
        return try decoder.sequence(kinds, at: 0)
    }

    private struct Decoder {
        let data: [UInt8]
        /// Offsets can point many items at the same bytes, so a small response could ask for a huge
        /// copy. Honest data never copies more than there is.
        var copied = 0

        mutating func sequence(_ kinds: [Kind], at base: Int) throws(DecodingFailure) -> [Value] {
            var values: [Value] = []
            var head = base
            for kind in kinds {
                values.append(try value(kind, head: head, base: base))
                head += Self.headSize(of: kind)
            }
            return values
        }

        static func headSize(of kind: Kind) -> Int {
            if case let .tuple(kinds) = kind, !isDynamic(kind) { return kinds.reduce(0) { $0 + headSize(of: $1) } }
            return 32
        }

        static func isDynamic(_ kind: Kind) -> Bool {
            switch kind {
            case .bytes, .string, .array: true
            case let .tuple(kinds): kinds.contains(where: isDynamic)
            default: false
            }
        }

        private mutating func value(_ kind: Kind, head: Int, base: Int) throws(DecodingFailure) -> Value {
            guard Self.isDynamic(kind) else { return try fixedValue(kind, at: head) }
            let start = base + (try int(at: head))
            switch kind {
            case .bytes: return .bytes(try bytes(at: start))
            case .string: return .string(String(decoding: try bytes(at: start), as: UTF8.self))
            case let .tuple(kinds): return .tuple(try sequence(kinds, at: start))
            case let .array(element):
                let count = try int(at: start)
                let first = start + 32
                guard count <= (data.count - first) / Self.headSize(of: element) else {
                    throw DecodingFailure(reason: "array longer than the data")
                }
                return .array(try sequence(Array(repeating: element, count: count), at: first))
            default: throw DecodingFailure(reason: "unexpected type")
            }
        }

        private mutating func fixedValue(_ kind: Kind, at offset: Int) throws(DecodingFailure) -> Value {
            if case let .tuple(kinds) = kind { return .tuple(try sequence(kinds, at: offset)) }
            let word = try word(at: offset)
            switch kind {
            case let .uint(bits):
                let value = BigUInt(word)
                guard value.bitWidth <= bits else { throw DecodingFailure(reason: "uint\(bits) out of range") }
                return .uint(value)
            case let .int(bits):
                let raw = BigInt(BigUInt(word))
                let value = raw.magnitude.bitWidth == 256 ? raw - (BigInt(1) << 256) : raw
                let limit = BigInt(1) << (bits - 1)
                guard value >= -limit, value < limit else { throw DecodingFailure(reason: "int\(bits) out of range") }
                return .int(value)
            case .address:
                guard let address = Address(bytes: word.suffix(20)), word.prefix(12).allSatisfy({ $0 == 0 }) else {
                    throw DecodingFailure(reason: "not an address")
                }
                return .address(address)
            case .bool:
                let value = BigUInt(word)
                guard value <= 1 else { throw DecodingFailure(reason: "not a bool") }
                return .bool(value == 1)
            case let .fixed(size): return .fixed(word.prefix(size))
            default: throw DecodingFailure(reason: "unexpected type")
            }
        }

        private func word(at offset: Int) throws(DecodingFailure) -> Data {
            guard offset >= 0, offset <= data.count - 32 else { throw DecodingFailure(reason: "data ended early") }
            return Data(data[offset ..< offset + 32])
        }

        /// A length or an offset: anything past the end of the data is wrong.
        private func int(at offset: Int) throws(DecodingFailure) -> Int {
            let value = BigUInt(try word(at: offset))
            guard value <= data.count else { throw DecodingFailure(reason: "offset past the end") }
            return Int(value)
        }

        private mutating func bytes(at offset: Int) throws(DecodingFailure) -> Data {
            let length = try int(at: offset)
            let start = offset + 32
            guard length <= data.count - start else { throw DecodingFailure(reason: "bytes longer than the data") }
            copied += length
            guard copied <= data.count else { throw DecodingFailure(reason: "overlapping data") }
            return Data(data[start ..< start + length])
        }
    }
}

extension ABI.Value {
    var uint: BigUInt? { if case let .uint(value) = self { value } else { nil } }
    var int: BigInt? { if case let .int(value) = self { value } else { nil } }
    var address: Address? { if case let .address(value) = self { value } else { nil } }
    var bool: Bool? { if case let .bool(value) = self { value } else { nil } }
    var data: Data? {
        switch self {
        case let .bytes(value), let .fixed(value): value
        default: nil
        }
    }
    var string: String? { if case let .string(value) = self { value } else { nil } }
    var array: [ABI.Value]? { if case let .array(value) = self { value } else { nil } }
    var tuple: [ABI.Value]? { if case let .tuple(value) = self { value } else { nil } }
}
