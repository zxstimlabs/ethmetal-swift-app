import BigInt
import Foundation

/// What one address holds on one chain, all read at the same block.
public struct ChainBalances: Hashable, Sendable {
    /// Ether, even at zero, then every token above zero.
    public let holdings: [Holding]
    /// Tokens whose contract didn't answer. They might be held, so they're reported and never taken
    /// for zero.
    public let unreadable: [Asset]
    /// The block's time.
    public let asOf: Date

    public init(holdings: [Holding], unreadable: [Asset] = [], asOf: Date) {
        self.holdings = holdings
        self.unreadable = unreadable
        self.asOf = asOf
    }
}

/// Reads ether and token balances with Multicall3: one `eth_call` per address, and one HTTP request
/// for all of them.
public struct BalanceLoader: Sendable {
    private let rpc: any RPCCaller
    private let chain: ChainID
    /// Balance reads in one `eth_call`. Servers limit the gas of a call; this stays far under.
    private static let bundleSize = 450

    public init(rpc: any RPCCaller, chain: ChainID) {
        self.rpc = rpc
        self.chain = chain
    }

    /// One result per address. One address failing doesn't affect the others.
    @concurrent public func balances(of addresses: [Address], tokens: [Asset]) async throws -> [Address: Result<ChainBalances, RPCFailure>] {
        let tokens = tokens.filter { $0.id.chain == chain && $0.id.token != nil }
        let bundles = stride(from: 0, to: max(tokens.count, 1), by: Self.bundleSize).map {
            Array(tokens[min($0, tokens.count) ..< min($0 + Self.bundleSize, tokens.count)])
        }
        let addresses = Array(Set(addresses))
        let calls = addresses.flatMap { address in
            bundles.enumerated().map { index, bundle in Multicall3.bundle(Self.reads(address, tokens: bundle, isFirst: index == 0)) }
        }
        let replies = try await rpc.call(calls, at: .latest)
        return Dictionary(uniqueKeysWithValues: addresses.enumerated().map { index, address in
            let own = replies[index * bundles.count ..< (index + 1) * bundles.count]
            return (address, Self.combine(Array(own), bundles: bundles, chain: chain))
        })
    }

    private static func reads(_ address: Address, tokens: [Asset], isFirst: Bool) -> [ContractCall] {
        (isFirst ? [Multicall3.timestamp, Multicall3.etherBalance(of: address)] : [])
            + tokens.compactMap(\.id.token).map { ContractCall($0, ERC20.balanceOf, [.address(address)]) }
    }

    private static func combine(_ replies: [Result<Data, RPCFailure>], bundles: [[Asset]], chain: ChainID) -> Result<ChainBalances, RPCFailure> {
        Result { () throws(RPCFailure) -> ChainBalances in
            var holdings: [Holding] = []
            var unreadable: [Asset] = []
            var asOf = Date.distantPast
            for (index, (reply, bundle)) in zip(replies, bundles).enumerated() {
                var results = try Multicall3.unbundle(reply.get(), count: bundle.count + (index == 0 ? 2 : 0))[...]
                if index == 0 {
                    guard let time = try results.removeFirst()?.decodedUInt(), let ether = try results.removeFirst()?.decodedUInt(), time < 1 << 33 else {
                        throw .malformed(host: "The server", reason: "the ether balance is missing")
                    }
                    asOf = Date(timeIntervalSince1970: TimeInterval(Int(time)))
                    holdings.append(Holding(asset: .ether(on: chain), amount: ether))
                }
                for (token, data) in zip(bundle, results) {
                    guard let amount = try? data?.decodedUInt() else {
                        unreadable.append(token)
                        continue
                    }
                    if amount > 0 { holdings.append(Holding(asset: token, amount: amount)) }
                }
            }
            return ChainBalances(holdings: holdings, unreadable: unreadable, asOf: asOf)
        }
    }
}
