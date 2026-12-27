import BigInt
import Foundation
import Synchronization
import Testing
@testable import EthmetalKit

/// Vitalik Buterin's public address, and other well-known ones, for examples.
enum Example {
    static let vitalik = Address(literal: "0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045")
    static let deposit = Address(literal: "0x00000000219ab540356cBB839Cbe05303d7705Fa")
    static let dead = Address(literal: "0x000000000000000000000000000000000000dEaD")

    static let usdc = TokenList.bundled.tokens(on: .evm(1)).first { $0.symbol == "USDC" }!
    static let baseUSDC = TokenList.bundled.tokens(on: .evm(8453)).first { $0.symbol == "USDC" }!
    static let link = TokenList.bundled.tokens(on: .evm(1)).first { $0.symbol == "LINK" }!
    static let weth = TokenList.bundled.tokens(on: .evm(1)).first { $0.symbol == "WETH" }!
}

/// A JSON-RPC server made of a closure.
final class StubRPC: RPCCaller {
    typealias Handler = @Sendable (RPCRequest) throws(RPCFailure) -> JSONValue
    private let handler: Handler
    private let log = Mutex<[[RPCRequest]]>([])

    init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    var batches: [[RPCRequest]] { log.withLock { $0 } }

    func send(_ requests: [RPCRequest], needs _: RPCNeeds) async throws -> [Result<JSONValue, RPCFailure>] {
        try Task.checkCancellation()
        log.withLock { $0.append(requests) }
        return requests.map { request in Result { () throws(RPCFailure) in try handler(request) } }
    }
}

extension RPCFailure {
    static let offline = RPCFailure.unreachable(host: "rpc.example", reason: "The Internet connection appears to be offline.")
    static let missingState = RPCFailure.rpc(host: "rpc.example", code: -32000, message: "missing trie node abc", data: nil)

    static func revert(_ data: Data) -> RPCFailure {
        .rpc(host: "rpc.example", code: 3, message: "execution reverted", data: data)
    }
}

extension RPCRequest {
    /// The contract and call data of an `eth_call`.
    var call: (to: Address, data: Data)? {
        guard method == "eth_call", let to = params.first?["to"]?.string, let data = params.first?["data"]?.string.flatMap({ Data(hexString: $0) }) else { return nil }
        return try? (Address(parsing: to), data)
    }
}

/// Answers Multicall3 bundles from a table of balances, as a chain would.
struct StubChain: Sendable {
    var ether: [Address: BigUInt] = [:]
    var tokens: [Address: [Address: BigUInt]] = [:]
    /// Tokens whose `balanceOf` fails.
    var broken: Set<Address> = []
    var time = 1_798_344_000

    func answer(_ request: RPCRequest) throws(RPCFailure) -> JSONValue {
        guard let call = request.call, call.to == Multicall3.address,
              let calls = try call.data.dropFirst(4).asData.decoded([.array(.tuple([.address, .bool, .bytes]))])[0].array
        else { throw .rpc(host: "rpc.example", code: -32601, message: "unexpected \(request.method)", data: nil) }
        let results = calls.map { call -> ABI.Value in
            let target = call.tuple![0].address!
            let data = call.tuple![2].data!
            guard let answer = read(target, data) else { return .tuple([.bool(false), .bytes(Data())]) }
            return .tuple([.bool(true), .bytes(answer)])
        }
        return .string(ABI.encode([.array(results)]).hex)
    }

    private func read(_ target: Address, _ data: Data) -> Data? {
        let account = Address(bytes: data.suffix(20))
        switch data.prefix(4) {
        case ABI.selector("getCurrentBlockTimestamp()"): return BigUInt(time).word
        case ABI.selector("getEthBalance(address)"): return (account.flatMap { ether[$0] } ?? 0).word
        case ERC20.balanceOf: return broken.contains(target) ? nil : (account.flatMap { tokens[target]?[$0] } ?? 0).word
        default: return nil
        }
    }
}

extension Data {
    var asData: Data { Data(self) }
}

/// Numbers that look random and are the same every run.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
