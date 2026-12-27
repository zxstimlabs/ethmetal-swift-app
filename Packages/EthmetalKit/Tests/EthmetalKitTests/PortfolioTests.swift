import BigInt
import Foundation
import Testing
@testable import EthmetalKit

private let ether = BigUInt(10).power(18)
private let mainnet = ChainID.evm(1)
private let base = ChainID.evm(8453)

struct TokenListTests {
    @Test func `the bundled list is sound`() {
        let tokens = TokenList.bundled.tokens
        #expect(tokens.count > 100)
        #expect(Set(tokens.map(\.id)).count == tokens.count)
        #expect(tokens.allSatisfy { (0 ... 36).contains($0.decimals) && !$0.symbol.isEmpty && Chain.with($0.id.chain) != nil })
        for chain in Chain.all { #expect(tokens.contains { $0.id == .token(chain.wrappedEther, on: chain.id) }) }
    }

    @Test func `the same token on other chains shares a group`() {
        #expect(Example.usdc.group != nil)
        #expect(Example.usdc.group == Example.baseUSDC.group)
        #expect(Example.usdc.group != Example.link.group)
        // The list is edited by hand. A group is named after its first token, and has one per chain.
        for (group, members) in Dictionary(grouping: TokenList.bundled.tokens.filter { $0.group != nil }, by: { $0.group! }) {
            #expect(members.count > 1, "\(group)")
            #expect(Set(members.map(\.id.chain)).count == members.count, "\(group)")
            #expect(members.contains { "1:\($0.id.token!.lowercased)" == group && $0.id.chain == mainnet }, "\(group)")
        }
    }

    @Test func `asset names say chain and contract`() throws {
        #expect(Example.usdc.id.rawValue == "eip155:1/erc20:0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48")
        #expect(Example.usdc.id.chain == mainnet)
        #expect(Example.usdc.id.token?.checksummed == "0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48")
        #expect(AssetID.ether(on: base).rawValue == "eip155:8453/slip44:60")
        #expect(AssetID.ether(on: base).token == nil)
        #expect(AssetID(rawValue: "bip122:000000000019d6689c085ae165831e93/slip44:0").chain.rawValue == "bip122:000000000019d6689c085ae165831e93")
    }

    @Test func `reads an unlisted token's own details`() async throws {
        func lookup(_ answers: [ABI.Value?]) -> TokenLookup {
            let data = ABI.encode([.array(answers.map { .tuple([.bool($0 != nil), .bytes($0.map { ABI.encode([$0]) } ?? Data())]) })])
            return TokenLookup(rpc: StubRPC { _ in .string(data.hex) }, chain: .ethereum)
        }
        let token = try await lookup([.string("TKN\u{202E}\n"), .string("Token"), .uint(6)]).token(at: Example.dead)
        #expect(token == Asset(id: .token(Example.dead, on: mainnet), symbol: "TKN", name: "Token", decimals: 6, isListed: false))
        // MKR and other early tokens answer with 32 bytes instead of a string.
        #expect(try await lookup([.fixed(Data("MKR".utf8)), nil, .uint(18)]).token(at: Example.dead).name == "MKR")
        await #expect(throws: TokenLookup.NotAToken.self) { try await lookup([nil, nil, nil]).token(at: Example.dead) }
        await #expect(throws: TokenLookup.NotAToken.self) { try await lookup([.string("TKN"), nil, .uint(300)]).token(at: Example.dead) }
    }
}

struct BalanceLoaderTests {
    @Test func `reads ether and tokens, and leaves out what's empty`() async throws {
        let chain = StubChain(ether: [Example.vitalik: ether * 3], tokens: [Example.usdc.id.token!: [Example.vitalik: 1_500_000, Example.dead: 7]])
        let rpc = StubRPC { request throws(RPCFailure) in try chain.answer(request) }
        let tokens = TokenList.bundled.tokens(on: mainnet)
        let results = try await BalanceLoader(rpc: rpc, chain: mainnet).balances(of: [Example.vitalik, Example.dead], tokens: tokens)
        let vitalik = try #require(try results[Example.vitalik]?.get())
        #expect(vitalik.holdings == [Holding(asset: .ether(on: mainnet), amount: ether * 3), Holding(asset: Example.usdc, amount: 1_500_000)])
        #expect(vitalik.unreadable.isEmpty)
        #expect(vitalik.asOf == Date(timeIntervalSince1970: TimeInterval(chain.time)))
        let dead = try #require(try results[Example.dead]?.get())
        #expect(dead.holdings == [Holding(asset: .ether(on: mainnet), amount: 0), Holding(asset: Example.usdc, amount: 7)])
        // Everything in one request, a call per address.
        #expect(rpc.batches.count == 1)
        #expect(rpc.batches[0].count == 2)
    }

    @Test func `a token that doesn't answer is reported, not taken for zero`() async throws {
        let chain = StubChain(broken: [Example.link.id.token!])
        let results = try await BalanceLoader(rpc: StubRPC { request throws(RPCFailure) in try chain.answer(request) }, chain: mainnet)
            .balances(of: [Example.vitalik], tokens: [Example.usdc, Example.link])
        #expect(try results[Example.vitalik]?.get().unreadable == [Example.link])
    }

    @Test func `splits a long list into several calls`() async throws {
        let tokens = (1 ... 1000).map { index in
            Asset(id: .token(Address(bytes: BigUInt(index).word.suffix(20))!, on: mainnet), symbol: "T\(index)", name: "", decimals: 0, isListed: true)
        }
        let chain = StubChain(tokens: Dictionary(uniqueKeysWithValues: tokens.enumerated().map { ($1.id.token!, [Example.vitalik: BigUInt($0 + 1)]) }))
        let rpc = StubRPC { request throws(RPCFailure) in try chain.answer(request) }
        let holdings = try #require(try await BalanceLoader(rpc: rpc, chain: mainnet).balances(of: [Example.vitalik], tokens: tokens)[Example.vitalik]?.get().holdings)
        #expect(rpc.batches[0].count == 3)
        #expect(holdings.dropFirst().map(\.amount) == (1 ... 1000).map { BigUInt($0) })
    }

    @Test func `one address failing leaves the others`() async throws {
        let chain = StubChain(ether: [Example.dead: 5])
        let rpc = StubRPC { request throws(RPCFailure) in
            if request.call!.data.range(of: Example.vitalik.bytes) != nil { throw .offline }
            return try chain.answer(request)
        }
        let results = try await BalanceLoader(rpc: rpc, chain: mainnet).balances(of: [Example.vitalik, Example.dead], tokens: [])
        #expect(results[Example.vitalik] == .failure(.offline))
        #expect(try results[Example.dead]?.get().holdings.first?.amount == 5)
    }
}

struct TokenPriceTests {
    private let now = Date(timeIntervalSince1970: 1_798_344_000)

    private func response(_ json: String) throws -> DefiLlamaPrices.Response {
        try JSONDecoder().decode(DefiLlamaPrices.Response.self, from: Data(json.utf8))
    }

    private func quotes(_ fields: String) throws -> [AssetID: PriceQuote] {
        let key = "ethereum:0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48"
        return DefiLlamaPrices.quotes(in: try response("{\"coins\":{\"\(key)\":{\(fields)}}}"), assets: [key: Example.usdc], now: now)
    }

    @Test func `keeps every digit of a good price`() throws {
        let quote = try #require(try quotes("\"price\":0.9998394288000001,\"timestamp\":1798343900,\"confidence\":0.99,\"decimals\":6")[Example.usdc.id])
        #expect(quote.price.description == "0.9998394288000001")
        #expect(quote.asOf == Date(timeIntervalSince1970: 1_798_343_900))
    }

    @Test(arguments: [
        "\"price\":1,\"timestamp\":1798343900,\"confidence\":0.5",
        "\"price\":1,\"timestamp\":1798200000,\"confidence\":0.99",
        "\"price\":1,\"timestamp\":1798343900,\"confidence\":0.99,\"decimals\":18",
        "\"price\":0,\"timestamp\":1798343900,\"confidence\":0.99",
        "\"price\":-3,\"timestamp\":1798343900,\"confidence\":0.99",
    ]) func `an unsure, old, mismatched or absurd price is no price`(fields: String) throws {
        #expect(try quotes(fields).isEmpty)
    }

    @Test func `asks for tokens, never addresses, and in batches`() async throws {
        let (session, log) = StubHTTP.session { _ in .init(body: ["coins": [:]]) }
        let tokens = TokenList.bundled.tokens(on: mainnet)
        #expect(try await DefiLlamaPrices(session: session).prices(of: tokens + [.ether(on: mainnet)]).isEmpty)
        #expect(log.requests.count == (tokens.count + 79) / 80)
        #expect(log.requests.allSatisfy { $0.url.host() == "coins.llama.fi" && $0.method == "GET" })
        #expect(log.requests[0].url.path().hasPrefix("/prices/current/ethereum:0x"))
    }

    @Test func `says when prices can't be had`() async {
        let (session, _) = StubHTTP.session { _ in .init(status: 503) }
        await #expect(throws: DefiLlamaPrices.Failure(message: "coins.llama.fi answered HTTP 503 for token prices.")) { try await DefiLlamaPrices(session: session).prices(of: [Example.usdc]) }
    }
}

struct ValuationTests {
    private let wallet = Wallet(label: "Main", address: Example.vitalik)
    private let other = Wallet(label: "Other", address: Example.dead)
    private let time = Date(timeIntervalSince1970: 1_798_344_000)
    private let etherPrice = PriceState.quote(PriceQuote(price: Price(decimal: "2000")!, source: .uniswap(block: 1), asOf: .now))
    private let dollar = PriceState.quote(PriceQuote(price: Price(decimal: "1")!, source: .defiLlama, asOf: .now))

    private func read(_ holdings: [Holding], unreadable: [Asset] = []) -> ReadingState {
        ReadingState(balances: ChainBalances(holdings: holdings, unreadable: unreadable, asOf: time))
    }

    private func key(_ wallet: Wallet, _ chain: ChainID) -> ReadingKey { ReadingKey(address: wallet.address, chain: chain) }

    @Test func `adds up wallets and chains`() {
        let summary = Valuation.summary(
            wallets: [wallet, other],
            chains: [mainnet, base],
            readings: [
                key(wallet, mainnet): read([Holding(asset: .ether(on: mainnet), amount: ether), Holding(asset: Example.usdc, amount: 100_000_000)]),
                key(wallet, base): read([Holding(asset: .ether(on: base), amount: ether / 2), Holding(asset: Example.baseUSDC, amount: 50_000_000)]),
                key(other, mainnet): read([Holding(asset: .ether(on: mainnet), amount: 0)]),
                key(other, base): read([Holding(asset: .ether(on: base), amount: ether)]),
            ],
            prices: [.ether(on: mainnet): etherPrice, .ether(on: base): etherPrice, Example.usdc.id: dollar, Example.baseUSDC.id: dollar]
        )
        #expect(summary.total == USD(5150))
        #expect(summary.isComplete)
        #expect(summary.asOf == time)
        #expect(summary.assets.map(\.symbol) == ["ETH", "USDC"])
        #expect(summary.assets[0].amount == ether * 5 / 2)
        #expect(summary.assets[0].chains == [mainnet, base])
        #expect(summary.assets[0].positions.count == 3)
        #expect(summary.assets[1].value == USD(150))
    }

    @Test func `adds up a token with different decimals on two chains`() {
        let fine = Asset(id: Example.baseUSDC.id, symbol: "USDC", name: "", decimals: 18, group: Example.usdc.group, isListed: true)
        let summary = Valuation.summary(wallets: [wallet], chains: [mainnet, base], readings: [
            key(wallet, mainnet): read([Holding(asset: Example.usdc, amount: 1_000_000)]),
            key(wallet, base): read([Holding(asset: fine, amount: ether * 2)]),
        ], prices: [Example.usdc.id: dollar, fine.id: dollar])
        #expect(summary.assets.count == 1)
        #expect(Units.format(summary.assets[0].amount, decimals: summary.assets[0].decimals) == "3")
        #expect(summary.total == USD(3))
    }

    @Test func `a bridged token that lost its peg stands alone`() {
        let half = PriceState.quote(PriceQuote(price: Price(decimal: "0.5")!, source: .defiLlama, asOf: .now))
        let summary = Valuation.summary(wallets: [wallet], chains: [mainnet, base], readings: [
            key(wallet, mainnet): read([Holding(asset: Example.usdc, amount: 1_000_000)]),
            key(wallet, base): read([Holding(asset: Example.baseUSDC, amount: 1_000_000)]),
        ], prices: [Example.usdc.id: dollar, Example.baseUSDC.id: half])
        #expect(summary.assets.count == 2)
        #expect(Set(summary.assets.map(\.id)).count == 2)
        #expect(summary.total == USD(scaled: USD.unit * 3 / 2))
    }

    @Test func `a chain that can't be read is a gap, and the total says it's incomplete`() {
        let summary = Valuation.summary(wallets: [wallet, other], chains: [mainnet, base], readings: [
            key(wallet, mainnet): read([Holding(asset: .ether(on: mainnet), amount: ether)]),
            key(other, mainnet): read([]),
            key(wallet, base): ReadingState(failure: "It's down."),
            key(other, base): ReadingState(failure: "It's down."),
        ], prices: [.ether(on: mainnet): etherPrice])
        #expect(summary.total == USD(2000))
        #expect(!summary.isComplete)
        #expect(summary.notices(names: [wallet.id: "Main", other.id: "Other"]) == [
            Notice(title: "Base couldn't be read", detail: "What Main and Other hold there isn't in the total. It's down."),
        ])
    }

    @Test func `chains that fail alike share a notice`() {
        let down = ReadingState(failure: "It's down.")
        let all = Valuation.summary(wallets: [wallet, other], chains: [mainnet, base], readings: [
            key(wallet, mainnet): down, key(other, mainnet): down, key(wallet, base): down, key(other, base): down,
        ], prices: [:])
        #expect(all.notices(names: [wallet.id: "Main", other.id: "Other"]) == [
            Notice(title: "Ethereum and Base couldn't be read", detail: "What Main and Other hold there isn't in the total. It's down."),
        ])
        // Not when it isn't the same wallets, or the same cause.
        let mixed = Valuation.summary(wallets: [wallet, other], chains: [mainnet, base], readings: [
            key(wallet, mainnet): down, key(other, mainnet): down,
            key(wallet, base): ReadingState(failure: "It's slow."), key(other, base): down,
        ], prices: [:])
        #expect(mixed.notices(names: [wallet.id: "Main", other.id: "Other"]).map(\.title) == [
            "Ethereum couldn't be read", "Base couldn't be read", "Base couldn't be read",
        ])
    }

    @Test func `a chain is worth zero only when it was read and is empty`() {
        let summary = Valuation.summary(wallets: [wallet], chains: [mainnet, base, Chain.arbitrum.id], readings: [
            key(wallet, mainnet): read([Holding(asset: .ether(on: mainnet), amount: ether)]),
            key(wallet, base): read([Holding(asset: .ether(on: base), amount: 0)]),
            key(wallet, Chain.arbitrum.id): ReadingState(failure: "It's down."),
        ], prices: [.ether(on: mainnet): etherPrice])
        #expect(summary.value(on: mainnet) == USD(2000))
        #expect(summary.value(on: base) == .zero)
        #expect(summary.value(on: Chain.arbitrum.id) == nil)
        let unpriced = Valuation.summary(wallets: [wallet], chains: [mainnet], readings: [
            key(wallet, mainnet): read([Holding(asset: Example.link, amount: ether)]),
        ], prices: [Example.link.id: .none])
        #expect(unpriced.value(on: mainnet) == nil)
    }

    @Test func `nothing read means no total, not zero`() {
        let failed = Valuation.summary(wallets: [wallet], chains: [mainnet], readings: [key(wallet, mainnet): ReadingState(failure: "down")], prices: [:])
        #expect(failed.total == nil)
        #expect(!failed.isLoading)
        let loading = Valuation.summary(wallets: [wallet], chains: [mainnet], readings: [:], prices: [:])
        #expect(loading.total == nil)
        #expect(loading.isLoading)
        #expect(loading.gaps.isEmpty)
        // Some of it read as empty and the rest unknown isn't zero either.
        let half = Valuation.summary(wallets: [wallet], chains: [mainnet, base], readings: [
            key(wallet, mainnet): read([Holding(asset: .ether(on: mainnet), amount: 0)]), key(wallet, base): ReadingState(failure: "down"),
        ], prices: [:])
        #expect(half.total == nil)
    }

    @Test func `an empty wallet is worth zero`() {
        let summary = Valuation.summary(wallets: [wallet], chains: [mainnet], readings: [key(wallet, mainnet): read([Holding(asset: .ether(on: mainnet), amount: 0)])], prices: [.ether(on: mainnet): .failed("down")])
        #expect(summary.total == .zero)
        #expect(summary.isComplete)
        #expect(PortfolioSummary.empty.total == .zero)
    }

    @Test func `holdings without a price are listed and left out of the total`() {
        let summary = Valuation.summary(wallets: [wallet], chains: [mainnet], readings: [
            key(wallet, mainnet): read([Holding(asset: .ether(on: mainnet), amount: ether), Holding(asset: Example.link, amount: ether)]),
        ], prices: [.ether(on: mainnet): etherPrice, Example.link.id: .none])
        #expect(summary.total == USD(2000))
        #expect(summary.assets.map(\.symbol) == ["ETH", "LINK"])
        #expect(summary.assets[1].value == nil)
        #expect(summary.notices(names: [:]) == [Notice(title: "No reliable price for LINK", detail: "It isn't in the total.")])
    }

    @Test func `ETH's price failing is said once for all chains`() {
        let summary = Valuation.summary(wallets: [wallet], chains: [mainnet, base], readings: [
            key(wallet, mainnet): read([Holding(asset: .ether(on: mainnet), amount: ether)]),
            key(wallet, base): read([Holding(asset: .ether(on: base), amount: ether)]),
        ], prices: [.ether(on: mainnet): .failed("It's down."), .ether(on: base): .failed("It's down.")])
        #expect(summary.total == nil)
        #expect(summary.notices(names: [:]) == [Notice(title: "Couldn't load the price of ETH", detail: "It isn't in the total. It's down.")])
    }

    @Test func `older balances count, with their time`() {
        let state = ReadingState(balances: ChainBalances(holdings: [Holding(asset: .ether(on: mainnet), amount: ether)], asOf: time), failure: "It's down.")
        let summary = Valuation.summary(wallets: [wallet], chains: [mainnet], readings: [key(wallet, mainnet): state], prices: [.ether(on: mainnet): etherPrice])
        #expect(summary.total == USD(2000))
        #expect(summary.gaps == [.chain(mainnet, wallet: wallet.id, message: "It's down.", since: time)])
        #expect(summary.notices(names: [wallet.id: "Main"])[0].title == "Ethereum couldn't be updated")
    }

    @Test func `tokens that didn't answer are named`() {
        let summary = Valuation.summary(wallets: [wallet], chains: [mainnet], readings: [key(wallet, mainnet): read([], unreadable: [Example.link])], prices: [:])
        #expect(!summary.isComplete)
        #expect(summary.notices(names: [wallet.id: "Main"]) == [Notice(title: "LINK on Ethereum didn't answer", detail: "If Main holds any, it's missing here.")])
    }

    @Test func `writes times and lists plainly`() {
        #expect(Moment.text(Date(timeIntervalSince1970: 1_663_224_179), seconds: true, in: Moment.utc) == "15 Sep 2022, 06:42:59")
        #expect(PortfolioSummary.list(["A", "B", "C", "D"]) == "A, B, C and D")
        #expect(PortfolioSummary.list(["A", "B", "C", "D", "E"]) == "A, B, C and 2 more")
    }
}
