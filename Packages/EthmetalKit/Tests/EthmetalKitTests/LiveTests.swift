import BigInt
import Foundation
import Testing
@testable import EthmetalKit

/// Checks against the real network. Run with `ETHMETAL_LIVE_TESTS=1 swift test --filter Live`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ETHMETAL_LIVE_TESTS"] == "1"), .serialized)
struct LiveTests {
    private func client(_ chain: Chain) -> RPCClient { RPCClient(chain: chain, endpoints: chain.endpoints) }

    /// Ethereum balances of a public address, against Routescan's own record of them. It's an explorer
    /// whose API needs no key. Blockscout, Arbiscan and Basescan turn scripts away.
    @Test func `Ethereum balances match a block explorer`() async throws {
        struct Page: Decodable {
            struct Item: Decodable { let tokenAddress: String; let tokenQuantity: String }
            struct Link: Decodable { let next: String? }
            let items: [Item]
            let link: Link?
        }
        struct Balance: Decodable { let result: String }

        let address = Example.vitalik
        let host = "https://api.routescan.io"
        var theirs: [AssetID: BigUInt] = [:]
        var next: String? = "/v2/network/mainnet/evm/1/address/\(address.checksummed)/erc20-holdings?limit=50"
        var pages = 0
        while let path = next, pages < 40 {
            let page = try JSONDecoder().decode(Page.self, from: try await URLSession.shared.data(from: #require(URL(string: host + path))).0)
            for item in page.items { theirs[.token(try Address(parsing: item.tokenAddress), on: .evm(1))] = BigUInt(item.tokenQuantity) }
            next = page.link?.next
            pages += 1
            try await Task.sleep(for: .milliseconds(600))
        }
        let ether = try JSONDecoder().decode(Balance.self, from: try await URLSession.shared.data(from: #require(URL(string: "\(host)/v2/network/mainnet/evm/1/etherscan/api?module=account&action=balance&address=\(address.checksummed)&tag=latest"))).0)

        let tokens = TokenList.bundled.tokens(on: .evm(1))
        let ours = try #require(try await BalanceLoader(rpc: client(.ethereum), chain: .evm(1)).balances(of: [address], tokens: tokens)[address]).get()
        #expect(ours.unreadable.map(\.symbol) == [])
        #expect(ours.holdings[0].amount == BigUInt(ether.result))
        var matching: [String] = []
        for token in tokens {
            let mine = ours.holdings.first { $0.asset.id == token.id }?.amount ?? 0
            var explorer = theirs[token.id] ?? 0
            if mine > 0, theirs[token.id] == nil {
                // The list starts with the most valuable and this address was sent thousands of tokens,
                // so ask about the ones it didn't get to.
                try await Task.sleep(for: .milliseconds(600))
                let url = try #require(URL(string: "\(host)/v2/network/mainnet/evm/1/etherscan/api?module=account&action=tokenbalance&contractaddress=\(token.id.token!.checksummed)&address=\(address.checksummed)&tag=latest"))
                explorer = BigUInt(try JSONDecoder().decode(Balance.self, from: try await URLSession.shared.data(from: url).0).result) ?? 0
            }
            if mine != explorer {
                Issue.record("\(token.symbol): \(mine) here, \(explorer) on the explorer")
            } else if mine > 0 {
                matching.append(token.symbol)
            }
        }
        print("LIVE Ethereum: \(Units.format(ours.holdings[0].amount, decimals: 18)) ETH and \(matching.count) tokens match the explorer (it lists \(theirs.count)): \(matching.joined(separator: " "))")
    }

    /// The other chains, against plain reads from a server run by someone else.
    @Test(arguments: [Chain.arbitrum, .base]) func `balances match another server's`(chain: Chain) async throws {
        let address = Example.vitalik
        let other = RPCClient(chain: chain, endpoints: [try #require(chain.endpoints.first { !$0.isPrivate })])
        let own = RPCClient(chain: chain, endpoints: chain.endpoints.filter(\.isPrivate))
        let tokens = TokenList.bundled.tokens(on: chain.id)
        let ours = try #require(try await BalanceLoader(rpc: own, chain: chain.id).balances(of: [address], tokens: tokens)[address]).get()
        #expect(ours.unreadable.map(\.symbol) == [])
        let plain = try await other.call(tokens.map { ContractCall($0.id.token!, ERC20.balanceOf, [.address(address)]) }, at: .latest)
        let ether = try await other.send(RPCRequest("eth_getBalance", [.string(address.lowercased), "latest"]))
        #expect(ours.holdings[0].amount == ether.string.flatMap { BigUInt(quantity: $0) })
        var matching: [String] = []
        for (token, reply) in zip(tokens, plain) {
            let mine = ours.holdings.first { $0.asset.id == token.id }?.amount ?? 0
            let theirs = try reply.get().decodedUInt()
            if mine != theirs {
                Issue.record("\(token.symbol): \(mine) here, \(theirs) there")
            } else if mine > 0 {
                matching.append(token.symbol)
            }
        }
        print("LIVE \(chain.name): \(Units.format(ours.holdings[0].amount, decimals: 18)) ETH and \(matching.count) tokens match \(other.endpoints[0].host): \(matching.joined(separator: " "))")
    }

    @Test func `ENS names resolve, on-chain and off`() async throws {
        let ens = ENSResolver(rpc: client(.ethereum))
        #expect(try await ens.resolve("vitalik.eth")?.address == Example.vitalik)
        #expect(try await ens.resolve("jesse.base.eth")?.address != nil)
        #expect(try await ens.resolve("this-name-is-not-registered-28374.eth") == nil)
    }

    @Test func `the ETH price matches DefiLlama's`() async throws {
        let price = try await ETHPriceEngine(rpc: client(.ethereum)).latest()
        let quotes = try await DefiLlamaPrices().prices(of: [Example.weth, Example.usdc])
        let theirs = try #require(quotes[Example.weth.id]).price.approximate
        #expect(abs(price.price.approximate / theirs - 1) < 0.01)
        #expect(quotes[Example.usdc.id] != nil)
        print("LIVE ETH \(price.price.approximate) at block \(price.block), DefiLlama \(theirs)")
    }

    /// Prices the web app gives for the same moments.
    @Test(arguments: [(1_663_224_179, 15_537_393 ... 15_537_394), (1_583_971_200, 9_600_000 ... 9_700_000), (1_548_041_198, 7_101_817 ... 7_101_817)])
    func `past prices are found and proven`(time: Int, blocks: ClosedRange<Int>) async throws {
        let engine = ETHPriceEngine(rpc: client(.ethereum))
        let result = try await engine.price(at: time)
        #expect(blocks.contains(result.block.number))
        let proof = try await engine.prove(result)
        #expect(proof.isValid)
        print("LIVE \(time): \(Units.price(result.price)) at block \(result.block.number) from \(result.pool.label), \(result.probes) probes, \(result.duration)")
    }

    @Test func `a chart since 2019 loads`() async throws {
        let series = try await ETHPriceEngine(rpc: client(.ethereum)).series(from: ETHPriceLimits.earliest)
        #expect(series.points.count > 25)
        print("LIVE chart: \(series.points.count) points, \(series.missing) missing, \(series.duration)")
    }
}
