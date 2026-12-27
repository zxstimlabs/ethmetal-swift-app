import BigInt
import Foundation

/// The state to read: now, or after a past block.
public enum BlockRef: Hashable, Sendable {
    case latest
    case number(Int)

    var tag: JSONValue {
        switch self {
        case .latest: "latest"
        case let .number(number): .string("0x" + String(number, radix: 16))
        }
    }

    var needs: RPCNeeds {
        self == .latest ? .latest : .history
    }
}

struct ContractCall: Hashable, Sendable {
    let to: Address
    let data: Data

    init(_ to: Address, _ data: Data) {
        self.to = to
        self.data = data
    }

    init(_ to: Address, _ selector: Data, _ arguments: [ABI.Value] = []) {
        self.init(to, ABI.call(selector, arguments))
    }

    func request(at block: BlockRef) -> RPCRequest {
        RPCRequest("eth_call", [["to": .string(to.lowercased), "data": .string(data.hex)], block.tag])
    }
}

extension RPCCaller {
    /// Runs contract calls at one block, as one batch.
    func call(_ calls: [ContractCall], at block: BlockRef) async throws -> [Result<Data, RPCFailure>] {
        try await send(calls.map { $0.request(at: block) }, needs: block.needs).map { result in
            result.flatMap { value in
                guard let data = value.string.flatMap({ Data(hexString: $0) }) else {
                    return .failure(.malformed(host: "The server", reason: "a call's result isn't hex"))
                }
                return .success(data)
            }
        }
    }

    func call(_ call: ContractCall, at block: BlockRef = .latest) async throws -> Data {
        guard let result = try await self.call([call], at: block).first else {
            throw RPCFailure.malformed(host: "The server", reason: "no answer")
        }
        return try result.get()
    }
}

extension Data {
    /// This return data as ABI values, or the failure that says it isn't.
    func decoded(_ kinds: [ABI.Kind]) throws(RPCFailure) -> [ABI.Value] {
        do {
            return try ABI.decode(kinds, from: self)
        } catch {
            throw .malformed(host: "The server", reason: error.reason)
        }
    }

    func decodedUInt() throws(RPCFailure) -> BigUInt {
        try decoded([.uint256])[0].uint ?? 0
    }

    func decodedAddress() throws(RPCFailure) -> Address {
        try decoded([.address])[0].address ?? .zero
    }
}

/// Multicall3, at the same address on every chain here. It runs many reads in one `eth_call`, all
/// against the same block.
enum Multicall3 {
    static let address = Address(literal: "0xcA11bde05977b3631167028862bE2a173976CA11")
    private static let aggregate3 = ABI.selector("aggregate3((address,bool,bytes)[])")
    private static let getEthBalance = ABI.selector("getEthBalance(address)")
    private static let getCurrentBlockTimestamp = ABI.selector("getCurrentBlockTimestamp()")

    static func etherBalance(of account: Address) -> ContractCall {
        ContractCall(address, getEthBalance, [.address(account)])
    }

    static let timestamp = ContractCall(address, getCurrentBlockTimestamp)

    /// One call that runs `calls`, where one failing doesn't sink the rest.
    static func bundle(_ calls: [ContractCall]) -> ContractCall {
        ContractCall(address, aggregate3, [.array(calls.map { .tuple([.address($0.to), .bool(true), .bytes($0.data)]) })])
    }

    /// Each call's return data, or nil for one that failed.
    static func unbundle(_ data: Data, count: Int) throws(RPCFailure) -> [Data?] {
        let results = try data.decoded([.array(.tuple([.bool, .bytes]))])[0].array ?? []
        guard results.count == count else { throw .malformed(host: "The server", reason: "results are missing") }
        return results.map { result in
            guard let fields = result.tuple, fields[0].bool == true else { return nil }
            return fields[1].data
        }
    }
}

enum ERC20 {
    static let balanceOf = ABI.selector("balanceOf(address)")
    static let symbol = ABI.selector("symbol()")
    static let name = ABI.selector("name()")
    static let decimals = ABI.selector("decimals()")
}
