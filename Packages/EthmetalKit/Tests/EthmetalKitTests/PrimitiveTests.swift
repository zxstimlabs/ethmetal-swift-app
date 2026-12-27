import BigInt
import Foundation
import Testing
@testable import EthmetalKit

struct AddressTests {
    /// The examples in EIP-55 itself.
    @Test(arguments: [
        "0x52908400098527886E0F7030069857D2E4169EE7",
        "0x8617E340B3D01FA5F11F306F4090FD50E238070D",
        "0xde709f2102306220921060314715629080e2fb77",
        "0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed",
        "0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359",
        "0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB",
        "0xD1220A0cf47c7B9Be7A2E6BA89F429762e7b9aDb",
    ])
    func `checksums as EIP-55 does`(text: String) throws {
        #expect(try Address(parsing: text.lowercased()).checksummed == text)
        #expect(try Address(parsing: text).checksummed == text)
    }

    @Test func `a wrong checksum is a typo, not an address`() {
        #expect(throws: Address.ParseError.badChecksum) { try Address(parsing: "0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAeD") }
    }

    @Test(arguments: ["", "0x", "0x1234", "5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed", "0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed0", "0xzzAeb6053F3E94C9b9A09f33669435E7Ef1BeAed", "vitalik.eth"])
    func `rejects what isn't an address`(text: String) {
        #expect(throws: Address.ParseError.notAnAddress) { try Address(parsing: text) }
    }

    @Test func `round-trips through JSON`() throws {
        let data = try JSONEncoder().encode([Example.vitalik])
        #expect(String(decoding: data, as: UTF8.self) == "[\"0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045\"]")
        #expect(try JSONDecoder().decode([Address].self, from: data) == [Example.vitalik])
    }
}

struct HexTests {
    @Test func `keccak-256 is Ethereum's, not NIST's SHA3`() {
        #expect(keccak256("").hex == "0xc5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470")
        #expect(ABI.selector("transfer(address,uint256)").hex == "0xa9059cbb")
    }

    @Test func `parses odd digit counts`() {
        #expect(Data(hexString: "0xabc") == Data([0x0A, 0xBC]))
        #expect(Data(hexString: "0x") == Data())
        #expect(Data(hexString: "0xg1") == nil)
        #expect(BigUInt(quantity: "0x0") == 0)
        #expect(BigUInt(quantity: "0x") == nil)
        #expect(BigUInt(quantity: "12") == nil)
    }
}

struct MoneyTests {
    @Test func `values are exact`() throws {
        // 1.5 ETH at 1976.4994646870261
        let price = try #require(Price(decimal: "1976.4994646870261"))
        #expect(price.value(of: BigUInt(15) * BigUInt(10).power(17), decimals: 18).scaled == BigInt("2964749197030539150000"))
        // An amount and price a Double can't hold: 2^200 of a token at a tiny price.
        let tiny = try #require(Price(decimal: "0.0000000000000000000000001"))
        #expect(tiny.value(of: BigUInt(1) << 200, decimals: 0).scaled == (BigInt(1) << 200) / BigInt(10).power(7))
    }

    @Test(arguments: ["", ".", "1.", ".5", "-1", "1e5", "1,000", "abc", "1.2.3", "½"])
    func `rejects what isn't a plain decimal`(text: String) {
        #expect(Price(decimal: text) == nil)
    }

    @Test func `JSON numbers become prices without rounding`() throws {
        let decoded = try JSONDecoder().decode([Decimal].self, from: Data("[0.0000037618374000000003, 1976.4994646870261, 1.2e-7, 104000]".utf8))
        #expect(decoded.map { Price(decimal: "\($0)")?.description } == ["0.0000037618374000000003", "1976.4994646870261", "0.00000012", "104000"])
    }

    @Test func `formats dollars to the nearest cent`() {
        #expect(Units.dollars(USD(scaled: BigInt("1234567890123456789012"))) == "$1,234.57")
        #expect(Units.dollars(USD(1_234_567)) == "$1,234,567.00")
        #expect(Units.dollars(.zero) == "$0.00")
        #expect(Units.dollars(USD(scaled: 1)) == "<$0.01")
        #expect(Units.dollars(USD(scaled: USD.unit * 999_995 / 1000)) == "$1,000.00")
        #expect(Units.dollars(USD(-5)) == "-$5.00")
    }

    @Test func `formats unit prices, however small`() throws {
        #expect(Units.price(try #require(Price(decimal: "1976.4994646870261"))) == "$1,976.50")
        #expect(Units.price(try #require(Price(decimal: "0.9998394288000001"))) == "$0.9998")
        #expect(Units.price(try #require(Price(decimal: "0.0000037618374000000003"))) == "$0.000003762")
        #expect(Units.price(try #require(Price(decimal: "0.99999"))) == "$1.00")
        #expect(Units.price(try #require(Price(decimal: "0.5"))) == "$0.5")
        #expect(Units.price(try #require(Price(decimal: "1"))) == "$1.00")
    }

    @Test func `formats amounts`() {
        let ether = BigUInt(10).power(18)
        #expect(Units.format(ether * 3 / 2, decimals: 18) == "1.5")
        #expect(Units.format(1, decimals: 18) == "0.000000000000000001")
        #expect(Units.format(0, decimals: 18) == "0")
        #expect(Units.format(1_234_567, decimals: 0) == "1234567")
        #expect(Units.exact(BigUInt("1234567899999999999999999"), decimals: 18) == "1,234,567.899999999999999999")
        #expect(Units.exact(ether * 1000, decimals: 18) == "1,000")
        #expect(Units.exact(1, decimals: 18) == "0.000000000000000001")
        #expect(Units.short(ether * 3 / 2, decimals: 18) == "1.5")
        #expect(Units.short(BigUInt("1234567899999999999999999"), decimals: 18) == "1,234,567.89")
        #expect(Units.short(BigUInt("32123456789999999999"), decimals: 18) == "32.123456")
        #expect(Units.short(1, decimals: 18) == "<0.000001")
        #expect(Units.short(0, decimals: 18) == "0")
        #expect(Units.short(BigUInt(1_000_000) * ether, decimals: 18) == "1,000,000")
    }

    @Test func `never shows more than there is`() {
        // 0.9999999 ETH is not 1.
        #expect(Units.short(BigUInt("999999999999999999"), decimals: 18) == "0.999999")
    }

    @Test func `shares add up for a bar`() {
        #expect(USD(25).share(of: USD(100)) == 0.25)
        #expect(USD(25).share(of: .zero) == 0)
    }
}

struct ABITests {
    @Test func `encodes the Solidity documentation's example`() {
        // f(uint256,uint32[],bytes10,bytes) with (0x123, [0x456, 0x789], "1234567890", "Hello, world!")
        let encoded = ABI.encode([
            .uint(0x123),
            .array([.uint(0x456), .uint(0x789)]),
            .fixed(Data("1234567890".utf8)),
            .bytes(Data("Hello, world!".utf8)),
        ])
        let expected = """
        0000000000000000000000000000000000000000000000000000000000000123\
        0000000000000000000000000000000000000000000000000000000000000080\
        3132333435363738393000000000000000000000000000000000000000000000\
        00000000000000000000000000000000000000000000000000000000000000e0\
        0000000000000000000000000000000000000000000000000000000000000002\
        0000000000000000000000000000000000000000000000000000000000000456\
        0000000000000000000000000000000000000000000000000000000000000789\
        000000000000000000000000000000000000000000000000000000000000000d\
        48656c6c6f2c20776f726c642100000000000000000000000000000000000000
        """
        #expect(encoded.hex == "0x" + expected)
    }

    @Test func `decodes what it encodes`() throws {
        let kinds: [ABI.Kind] = [.uint256, .int(24), .address, .bool, .fixed(4), .bytes, .string, .array(.tuple([.bool, .bytes])), .tuple([.uint256, .string]), .tuple([.address, .bool])]
        let values: [ABI.Value] = [
            .uint(BigUInt(1) << 255), .int(-887_272), .address(Example.vitalik), .bool(true), .fixed(Data([1, 2, 3, 4])),
            .bytes(Data(repeating: 7, count: 33)), .string("ETH ◆"),
            .array([.tuple([.bool(true), .bytes(Data([1]))]), .tuple([.bool(false), .bytes(Data())])]),
            .tuple([.uint(5), .string("five")]), .tuple([.address(.zero), .bool(false)]),
        ]
        #expect(try ABI.decode(kinds, from: ABI.encode(values)) == values)
    }

    @Test func `refuses data that lies about its length`() {
        let huge = (BigUInt(1) << 255).word
        #expect(throws: ABI.DecodingFailure.self) { try ABI.decode([.bytes], from: huge) }
        #expect(throws: ABI.DecodingFailure.self) { try ABI.decode([.bytes], from: BigUInt(32).word + huge) }
        #expect(throws: ABI.DecodingFailure.self) { try ABI.decode([.array(.uint256)], from: BigUInt(32).word + BigUInt(1000).word) }
        #expect(throws: ABI.DecodingFailure.self) { try ABI.decode([.uint256], from: Data(count: 31)) }
        #expect(throws: ABI.DecodingFailure.self) { try ABI.decode([.uint256], from: Data()) }
        #expect(throws: ABI.DecodingFailure.self) { try ABI.decode([.uint(8)], from: BigUInt(256).word) }
        #expect(throws: ABI.DecodingFailure.self) { try ABI.decode([.bool], from: BigUInt(2).word) }
        #expect(throws: ABI.DecodingFailure.self) { try ABI.decode([.address], from: Data(repeating: 1, count: 32)) }
    }

    @Test func `refuses many items pointing at the same bytes`() {
        // 100 byte strings that all claim the same 3200 bytes.
        let offsets = (0 ..< 100).map { _ in BigUInt(3200).word }.reduce(Data(), +)
        let data = BigUInt(32).word + BigUInt(100).word + offsets + BigUInt(3200).word + Data(count: 3200)
        #expect(throws: ABI.DecodingFailure.self) { try ABI.decode([.array(.bytes)], from: data) }
    }

    @Test func `survives random data`() {
        var random = SeededGenerator(seed: 1)
        for _ in 0 ..< 2000 {
            let data = Data((0 ..< Int.random(in: 0 ... 400, using: &random)).map { _ in UInt8.random(in: 0 ... 3, using: &random) })
            _ = try? ABI.decode([.array(.tuple([.bool, .bytes])), .string], from: data)
            _ = try? RLP.decode(data)
        }
    }
}

struct RLPTests {
    @Test func `decodes Ethereum's examples`() throws {
        #expect(try RLP.decode(Data([0x83]) + Data("dog".utf8)) == .bytes(Data("dog".utf8)))
        #expect(try RLP.decode(Data([0xC8, 0x83]) + Data("cat".utf8) + Data([0x83]) + Data("dog".utf8)) == .list([.bytes(Data("cat".utf8)), .bytes(Data("dog".utf8))]))
        #expect(try RLP.decode(Data([0x80])) == .bytes(Data()))
        #expect(try RLP.decode(Data([0xC0])) == .list([]))
        #expect(try RLP.decode(Data([0x0F])) == .bytes(Data([0x0F])))
        #expect(try RLP.decode(Data([0xC7, 0xC0, 0xC1, 0xC0, 0xC3, 0xC0, 0xC1, 0xC0])) == .list([.list([]), .list([.list([])]), .list([.list([]), .list([.list([])])])]))
        let long = Data("Lorem ipsum dolor sit amet, consectetur adipisicing elit".utf8)
        #expect(try RLP.decode(Data([0xB8, 0x38]) + long) == .bytes(long))
    }

    @Test(arguments: [[0x83, 0x64], [0xB8], [0xB8, 0xFF], [0xC8, 0x83], [0x80, 0x00], [], [0xBF, 255, 255, 255, 255, 255, 255, 255, 255]] as [[UInt8]])
    func `refuses broken data`(bytes: [UInt8]) {
        #expect(throws: RLP.Failure.self) { try RLP.decode(Data(bytes)) }
    }
}
