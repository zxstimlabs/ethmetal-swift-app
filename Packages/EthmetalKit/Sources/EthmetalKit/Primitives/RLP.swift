import Foundation

/// Decodes Ethereum's RLP: a byte string, or a list of items. Reading only, for state proofs.
indirect enum RLP: Hashable, Sendable {
    case bytes(Data)
    case list([RLP])

    struct Failure: Error, Hashable {
        let reason: String
    }

    static func decode(_ data: Data) throws(Failure) -> RLP {
        let bytes = Array(data)
        var position = 0
        let item = try item(in: bytes, at: &position, end: bytes.count, depth: 0)
        guard position == bytes.count else { throw Failure(reason: "extra bytes after the item") }
        return item
    }

    private static func item(in bytes: [UInt8], at position: inout Int, end: Int, depth: Int) throws(Failure) -> RLP {
        guard depth < 32 else { throw Failure(reason: "nested too deeply") }
        guard position < end else { throw Failure(reason: "ended early") }
        let prefix = bytes[position]
        position += 1
        switch prefix {
        case 0 ..< 0x80:
            return .bytes(Data([prefix]))
        case 0x80 ..< 0xC0:
            let length = try length(prefix, short: 0x80, in: bytes, at: &position, end: end)
            defer { position += length }
            return .bytes(Data(bytes[position ..< position + length]))
        default:
            let length = try length(prefix, short: 0xC0, in: bytes, at: &position, end: end)
            let listEnd = position + length
            var items: [RLP] = []
            while position < listEnd {
                items.append(try item(in: bytes, at: &position, end: listEnd, depth: depth + 1))
            }
            return .list(items)
        }
    }

    private static func length(_ prefix: UInt8, short: UInt8, in bytes: [UInt8], at position: inout Int, end: Int) throws(Failure) -> Int {
        var length = Int(prefix - short)
        if length > 55 {
            let size = length - 55
            guard size <= 4, position + size <= end else { throw Failure(reason: "bad length") }
            length = bytes[position ..< position + size].reduce(0) { $0 << 8 | Int($1) }
            position += size
        }
        guard length <= end - position else { throw Failure(reason: "item longer than the data") }
        return length
    }
}
