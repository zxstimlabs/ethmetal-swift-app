import BigInt
import Foundation
import Synchronization
import Testing
@testable import EthmetalKit

private final class StubGateway: CCIPGateway {
    let asked = Mutex<[[String]]>([])
    let answer: @Sendable (Data) throws -> Data

    init(_ answer: @escaping @Sendable (Data) throws -> Data) { self.answer = answer }

    func request(_ urls: [String], sender _: Address, data: Data) async throws -> Data {
        asked.withLock { $0.append(urls) }
        return try answer(data)
    }
}

struct ENSTests {
    private let resolver = ENSResolver.universalResolver

    /// What the Universal Resolver returns for an address.
    private static func found(_ address: Address) -> JSONValue {
        .string(ABI.encode([.bytes(ABI.encode([.address(address)])), .address(Example.dead)]).hex)
    }

    private static func offchain(sender: Address, urls: [String], request: Data) -> RPCFailure {
        .revert(ABI.call(ABI.selector("OffchainLookup(address,string[],bytes,bytes4,bytes)"), [
            .address(sender), .array(urls.map(ABI.Value.string)), .bytes(request), .fixed(Data([1, 2, 3, 4])), .bytes(Data("extra".utf8)),
        ]))
    }

    @Test func `hashes and encodes names as ENS does`() throws {
        #expect(ENSResolver.node(of: "vitalik.eth").hex == "0xee6c4522aab0003e8d14cd40a6af439055fd2577951148c14b6cea9a53475835")
        #expect(ENSResolver.node(of: "eth").hex == "0x93cdeb708b7545dc668eb9280176169d1c33cfd8ed6f04690a0bcc88a93fc4ae")
        #expect(try ENSResolver.wireFormat(of: "vitalik.eth").hex == "0x07766974616c696b0365746800")
    }

    @Test func `normalizes names, and refuses ones that only look right`() throws {
        #expect(try ENSResolver.normalized("ViTaLiK.ETH") == "vitalik.eth")
        // A Cyrillic "і" among Latin letters.
        #expect(throws: ENSResolver.Failure.self) { try ENSResolver.normalized("vіtalik.eth") }
        #expect(throws: ENSResolver.Failure.self) { try ENSResolver.normalized("vita lik.eth") }
    }

    @Test(arguments: [("vitalik.eth", true), ("a.b.c", true), ("vitalik", false), ("vitalik.", false), (".eth", false), ("a b.eth", false), ("", false)])
    func `tells a name from other text`(text: String, isName: Bool) {
        #expect(ENSResolver.looksLikeName(text) == isName)
    }

    @Test func `resolves a name`() async throws {
        let rpc = StubRPC { request throws(RPCFailure) in
            guard let call = request.call, call.to == ENSResolver.universalResolver else { throw .offline }
            let fields = try Data(call.data.dropFirst(4)).decoded([.bytes, .bytes, .array(.string)])
            guard fields[0].data?.hex == "0x07766974616c696b0365746800" else { throw .offline }
            return Self.found(Example.vitalik)
        }
        #expect(try await ENSResolver(rpc: rpc).resolve("Vitalik.eth") == .init(name: "vitalik.eth", address: Example.vitalik))
    }

    @Test func `a name without an address gives nothing, and no zero address`() async throws {
        #expect(try await ENSResolver(rpc: StubRPC { _ in Self.found(.zero) }).resolve("empty.eth") == nil)
        let missing = StubRPC { _ throws(RPCFailure) in throw .revert(ABI.call(ABI.selector("ResolverNotFound(bytes)"), [.bytes(Data([0]))])) }
        #expect(try await ENSResolver(rpc: missing).resolve("missing.eth") == nil)
    }

    @Test func `being offline isn't the same as having no address`() async {
        await #expect(throws: RPCFailure.offline) { try await ENSResolver(rpc: StubRPC { _ throws(RPCFailure) in throw .offline }).resolve("vitalik.eth") }
    }

    @Test func `follows an off-chain name to its gateway and back`() async throws {
        let gateway = StubGateway { request in request + Data("signed".utf8) }
        let rpc = StubRPC { request throws(RPCFailure) in
            guard let call = request.call else { throw .offline }
            guard call.data.prefix(4) == Data([1, 2, 3, 4]) else {
                throw Self.offchain(sender: call.to, urls: ["https://gateway.example/{sender}/{data}"], request: Data("ask".utf8))
            }
            let fields = try Data(call.data.dropFirst(4)).decoded([.bytes, .bytes])
            guard fields[0].data == Data("asksigned".utf8), fields[1].data == Data("extra".utf8) else { throw .offline }
            return Self.found(Example.vitalik)
        }
        #expect(try await ENSResolver(rpc: rpc, gateway: gateway).resolve("name.cb.id")?.address == Example.vitalik)
        #expect(gateway.asked.withLock { $0 } == [["https://gateway.example/{sender}/{data}"]])
    }

    @Test func `does a batch of gateway requests itself`() async throws {
        let gateway = StubGateway { request in
            if request == Data("bad".utf8) { throw ENSResolver.Failure.lookup("down") }
            return request + Data("!".utf8)
        }
        let batch = ABI.call(ABI.selector("query((address,string[],bytes)[])"), [.array(["one", "bad"].map {
            .tuple([.address(Example.dead), .array([.string("https://\($0).example/{data}")]), .bytes(Data($0.utf8))])
        })])
        let rpc = StubRPC { request throws(RPCFailure) in
            guard let call = request.call else { throw .offline }
            guard call.data.prefix(4) == Data([1, 2, 3, 4]) else {
                throw Self.offchain(sender: call.to, urls: ["x-batch-gateway:true"], request: batch)
            }
            let answer = try Data(call.data.dropFirst(4)).decoded([.bytes, .bytes])[0].data!
            let fields = try answer.decoded([.array(.bool), .array(.bytes)])
            guard fields[0].array == [.bool(false), .bool(true)], fields[1].array?.first == .bytes(Data("one!".utf8)) else { throw .offline }
            return Self.found(Example.vitalik)
        }
        #expect(try await ENSResolver(rpc: rpc, gateway: gateway).resolve("name.base.eth")?.address == Example.vitalik)
    }

    @Test func `won't follow a lookup from another contract, or one that never ends`() async {
        let foreign = StubRPC { _ throws(RPCFailure) in throw Self.offchain(sender: Example.dead, urls: ["https://a.example"], request: Data()) }
        await #expect(throws: ENSResolver.Failure.self) { try await ENSResolver(rpc: foreign, gateway: StubGateway { $0 }).resolve("a.eth") }
        let endless = StubRPC { request throws(RPCFailure) in throw Self.offchain(sender: request.call!.to, urls: ["https://a.example"], request: Data()) }
        await #expect(throws: ENSResolver.Failure.self) { try await ENSResolver(rpc: endless, gateway: StubGateway { $0 }).resolve("a.eth") }
        #expect(endless.batches.count == 5)
    }

    @Test func `gateways are reached by GET or POST, over https on the public web only`() async throws {
        let (session, log) = StubHTTP.session { _ in .init(body: ["data": "0x1234"]) }
        let gateway = HTTPGateway(session: session)
        #expect(try await gateway.request(["https://a.example/{sender}/{data}.json"], sender: Example.vitalik, data: Data([0xAB])) == Data([0x12, 0x34]))
        #expect(log.requests[0].url.absoluteString == "https://a.example/0xd8da6bf26964af9d7eed9e03e53415d37aa96045/0xab.json")
        #expect(log.requests[0].method == "GET")
        _ = try await gateway.request(["https://a.example/"], sender: Example.vitalik, data: Data([0xAB]))
        #expect(log.requests[1].method == "POST")
        #expect(log.requests[1].json == ["data": "0xab", "sender": "0xd8da6bf26964af9d7eed9e03e53415d37aa96045"])
        for url in ["http://a.example/{data}", "https://192.168.1.1/{data}", "https://localhost/{data}", "https://router.local/{data}", "https://[::1]/{data}", "file:///etc/passwd"] {
            await #expect(throws: ENSResolver.Failure.self) { try await gateway.request([url], sender: Example.vitalik, data: Data()) }
        }
        #expect(log.requests.count == 2)
    }
}
