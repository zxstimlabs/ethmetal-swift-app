import BigInt
import Foundation
import Synchronization
import Testing
@testable import EthmetalKit

private struct StubPrices: TokenPriceSource {
    var answer: @Sendable ([Asset]) throws -> [AssetID: PriceQuote]
    func prices(of assets: [Asset]) async throws -> [AssetID: PriceQuote] { try answer(assets) }
}

@MainActor
struct PortfolioStoreTests {
    private let wallet = Wallet(label: "Main", address: Example.vitalik, ensName: "vitalik.eth", addedAt: Date(timeIntervalSince1970: 1_798_344_000))

    @Test func `wallets are still there after a restart`() throws {
        let storage = InMemoryStorage()
        let store = PortfolioStore(storage: storage)
        try store.add(wallet)
        try store.add(Wallet(label: "Second", address: Example.dead))
        var edited = wallet
        edited.label = "Renamed"
        try store.update(edited)
        let reopened = PortfolioStore(storage: storage)
        #expect(reopened.wallets.map(\.label) == ["Renamed", "Second"])
        #expect(reopened.wallets[0] == edited)
        try reopened.removeWallet(wallet.id)
        #expect(PortfolioStore(storage: storage).wallets.map(\.label) == ["Second"])
    }

    @Test func `files on disk work the same`() throws {
        let directory = URL.temporaryDirectory.appending(path: "EthmetalKitTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = FileStorage(directory: directory)
        try PortfolioStore(storage: storage).add(wallet)
        #expect(PortfolioStore(storage: storage).wallets == [wallet])
    }

    @Test func `the same address can't be added twice`() throws {
        let store = PortfolioStore(storage: InMemoryStorage())
        try store.add(wallet)
        #expect(throws: PortfolioStore.Refusal.duplicate(label: "Main")) { try store.add(Wallet(label: "Again", address: Example.vitalik)) }
        let second = Wallet(label: "Second", address: Example.dead)
        try store.add(second)
        #expect(throws: PortfolioStore.Refusal.duplicate(label: "Main")) { try store.update(Wallet(id: second.id, label: "Second", address: Example.vitalik)) }
    }

    @Test func `keeps kinds of sources a newer version added`() throws {
        let json = """
        {"version":1,"customTokens":[],"sources":[{"kind":"kraken","label":"Kraken","options":{"margin":true,"limit":12345678901234567890}},
        {"kind":"evm-address","id":"\(wallet.id)","label":"Main","address":"\(Example.vitalik.checksummed)","addedAt":0}]}
        """
        let storage = InMemoryStorage(["portfolio": Data(json.utf8)])
        let store = PortfolioStore(storage: storage)
        #expect(store.wallets.map(\.label) == ["Main"])
        try store.add(Wallet(label: "Second", address: Example.dead))
        let saved = try JSONDecoder().decode(JSONValue.self, from: #require(try storage.load("portfolio")))
        let kraken = saved["sources"]?.array?.first { $0["kind"] == "kraken" }
        #expect(kraken?["options"]?["margin"] == .bool(true))
        #expect(kraken?["label"] == "Kraken")
    }

    @Test(arguments: ["not json", "{\"version\":99,\"sources\":[],\"customTokens\":[]}"])
    func `a file it can't read is set aside, never overwritten`(contents: String) throws {
        let storage = InMemoryStorage(["portfolio": Data(contents.utf8)])
        let store = PortfolioStore(storage: storage)
        #expect(store.problem != nil)
        #expect(store.wallets.isEmpty)
        #expect(storage.keys == ["portfolio"])
        try store.add(wallet)
        #expect(try storage.load("portfolio-unreadable") == Data(contents.utf8))
        #expect(PortfolioStore(storage: storage).wallets == [wallet])
        #expect(store.problem == nil)
    }

    @Test func `a change that can't be saved isn't shown as if it was`() {
        struct Full: DataStorage {
            func load(_: String) throws -> Data? { nil }
            func save(_: Data, for _: String) throws { throw CocoaError(.fileWriteOutOfSpace) }
            func setAside(_: String) throws {}
        }
        let store = PortfolioStore(storage: Full())
        #expect(throws: PortfolioStore.Refusal.self) { try store.add(wallet) }
        #expect(store.wallets.isEmpty)
    }

    @Test func `wallets can be reordered`() throws {
        let store = PortfolioStore(storage: InMemoryStorage())
        for (index, address) in [Example.vitalik, Example.dead, Example.deposit].enumerated() { try store.add(Wallet(label: "\(index)", address: address)) }
        try store.moveWallets(from: [0], to: 3)
        #expect(store.wallets.map(\.label) == ["1", "2", "0"])
        try store.moveWallets(from: [2], to: 0)
        #expect(store.wallets.map(\.label) == ["0", "1", "2"])
    }

    @Test func `custom tokens are kept, and listed ones refused`() throws {
        let storage = InMemoryStorage()
        let store = PortfolioStore(storage: storage)
        let token = Asset(id: .token(Example.dead, on: .evm(1)), symbol: "TKN", name: "Token", decimals: 6, isListed: false)
        try store.addToken(token)
        #expect(PortfolioStore(storage: storage).customTokens == [token])
        #expect(throws: PortfolioStore.Refusal.duplicateToken(symbol: "TKN")) { try store.addToken(token) }
        #expect(throws: PortfolioStore.Refusal.duplicateToken(symbol: "USDC")) { try store.addToken(Example.usdc) }
        try store.removeToken(token.id)
        #expect(store.customTokens.isEmpty)
    }
}

@MainActor
struct SettingsStoreTests {
    @Test func `settings are kept`() {
        let storage = InMemoryStorage()
        let store = SettingsStore(storage: storage)
        store.setChain(.base, isOn: false)
        store.settings.customServers[.evm(1)] = URL(string: "https://node.example/key")
        store.settings.usesTokenPrices = false
        let reopened = SettingsStore(storage: storage)
        #expect(reopened.settings == store.settings)
        #expect(reopened.chains == [.ethereum, .arbitrum])
        #expect(reopened.settings.endpoints(for: .ethereum).map(\.host) == ["node.example"])
    }

    @Test func `one chain always stays on`() {
        let store = SettingsStore(storage: InMemoryStorage())
        for chain in Chain.all { store.setChain(chain, isOn: false) }
        #expect(store.chains == [.base])
    }

    @Test func `without public servers only the private gateway is used`() {
        var settings = AppSettings()
        #expect(settings.endpoints(for: .base).count > 1)
        settings.usesPublicServers = false
        #expect(settings.endpoints(for: .base).map(\.host) == ["rpc.zxstim.com"])
    }

    @Test func `missing settings get their defaults`() throws {
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)) == AppSettings())
    }
}

@MainActor
struct PortfolioModelTests {
    private let wallet = Wallet(label: "Main", address: Example.vitalik)
    private let ether = BigUInt(10).power(18)

    private final class Switches: Sendable {
        let down = Mutex<Set<ChainID>>([])
        let chains: Mutex<[ChainID: StubChain]>
        init(_ chains: [ChainID: StubChain]) { self.chains = Mutex(chains) }
    }

    private func app(_ switches: Switches, prices: @escaping @Sendable ([Asset]) throws -> [AssetID: PriceQuote] = { _ in [:] }) -> AppModel {
        AppModel(storage: InMemoryStorage()) { settings in
            Connections(settings: settings, makeRPC: { chain, _ in
                StubRPC { request throws(RPCFailure) in
                    if switches.down.withLock({ $0.contains(chain.id) }) { throw .offline }
                    if request.call?.to == Multicall3.address { return try (switches.chains.withLock { $0[chain.id] } ?? StubChain()).answer(request) }
                    return try FakeMainnet().answer(request)
                }
            }, tokenPriceSource: StubPrices(answer: prices))
        }
    }

    @Test func `loads balances and prices for every chain`() async throws {
        let app = app(Switches([
            .evm(1): StubChain(ether: [Example.vitalik: ether], tokens: [Example.usdc.id.token!: [Example.vitalik: 5_000_000], Example.weth.id.token!: [Example.vitalik: ether]]),
            .evm(8453): StubChain(ether: [Example.vitalik: ether * 2]),
        ])) { assets in
            // Wrapped ether is priced as ether, not asked about.
            #expect(assets == [Example.usdc])
            return [Example.usdc.id: PriceQuote(price: Price(decimal: "1")!, source: .defiLlama, asOf: .now)]
        }
        try app.store.add(wallet)
        #expect(app.portfolio.summary().isLoading)
        await app.portfolio.refresh()
        let summary = app.portfolio.summary()
        #expect(summary.gaps == [])
        #expect(summary.total == USD(4 * 2500 + 5))
        #expect(app.portfolio.lastRefresh != nil)
        #expect(!app.portfolio.isRefreshing)
    }

    @Test func `a chain going down keeps its last balances, marked as old`() async throws {
        let switches = Switches([.evm(1): StubChain(ether: [Example.vitalik: ether]), .evm(8453): StubChain(ether: [Example.vitalik: ether])])
        let app = app(switches)
        try app.store.add(wallet)
        await app.portfolio.refresh()
        switches.down.withLock { $0 = [.evm(8453)] }
        await app.portfolio.refresh()
        #expect(app.portfolio.summary().total == USD(5000))
        guard case .chain(.evm(8453), _, _, since: .some) = app.portfolio.summary().gaps.first else { Issue.record("no gap"); return }
        switches.down.withLock { $0 = [] }
        await app.portfolio.refresh()
        #expect(app.portfolio.summary().isComplete)
    }

    @Test func `without ETH's price there's no total`() async throws {
        let switches = Switches([.evm(8453): StubChain(ether: [Example.vitalik: ether])])
        switches.down.withLock { $0 = [.evm(1)] }
        let app = app(switches)
        try app.store.add(wallet)
        await app.portfolio.refresh()
        let summary = app.portfolio.summary()
        #expect(summary.total == nil)
        #expect(summary.positions.count == 1)
        #expect(summary.gaps.count == 2) // Ethereum's balances, and the price.
    }

    @Test func `token prices failing or being off is said`() async throws {
        let switches = Switches([.evm(1): StubChain(tokens: [Example.usdc.id.token!: [Example.vitalik: 5_000_000]])])
        let app = app(switches) { _ in throw DefiLlamaPrices.Failure(message: "down") }
        try app.store.add(wallet)
        await app.portfolio.refresh()
        #expect(app.portfolio.summary().gaps == [.unpriced(Example.usdc, .failed("down"))])
        app.settings.settings.usesTokenPrices = false
        await app.portfolio.refresh()
        #expect(app.portfolio.summary().gaps == [.unpriced(Example.usdc, .off)])
    }

    @Test func `changing a wallet's address never shows the old one's balances`() async throws {
        let app = app(Switches([.evm(1): StubChain(ether: [Example.vitalik: ether, Example.dead: ether * 9])]))
        try app.store.add(wallet)
        await app.portfolio.refresh()
        #expect(app.portfolio.summary().total == USD(2500))
        var moved = wallet
        moved.address = Example.dead
        try app.store.update(moved)
        #expect(app.portfolio.summary().total == nil)
        #expect(app.portfolio.summary().isLoading)
        await app.portfolio.refresh()
        #expect(app.portfolio.summary().total == USD(22_500))
    }

    @Test func `a cancelled caller doesn't stop a refresh`() async throws {
        let app = app(Switches([.evm(1): StubChain(ether: [Example.vitalik: ether])]))
        try app.store.add(wallet)
        let caller = Task { await app.portfolio.refresh() }
        caller.cancel()
        await caller.value
        #expect(app.portfolio.summary().isComplete)
    }

    @Test func `no wallets is an empty portfolio`() async {
        let app = app(Switches([:]))
        await app.portfolio.refresh()
        #expect(app.portfolio.summary() == .empty)
    }
}

@MainActor
struct AddressEntryTests {
    private func entry(_ rpc: StubRPC) -> AddressEntry {
        AddressEntry(connections: Connections(settings: SettingsStore(storage: InMemoryStorage()), makeRPC: { _, _ in rpc }), delay: .zero)
    }

    @Test func `checks an address as it's typed`() {
        let entry = entry(StubRPC { _ throws(RPCFailure) in throw .offline })
        #expect(entry.state == .empty)
        entry.text = " 0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045\n"
        #expect(entry.state == .ready(Example.vitalik, ensName: nil))
        entry.text = "0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96046"
        guard case .failed = entry.state else { Issue.record("a typo"); return }
        entry.text = "0xd8dA"
        #expect(entry.state == .incomplete(nil))
        entry.text = "0xhello"
        guard case .incomplete(.some) = entry.state else { Issue.record("not hex"); return }
    }

    @Test func `looks a name up and keeps it`() async {
        let entry = entry(StubRPC { _ in .string(ABI.encode([.bytes(ABI.encode([.address(Example.vitalik)])), .address(.zero)]).hex) })
        entry.text = "Vitalik.eth"
        #expect(entry.state == .lookingUp(name: "Vitalik.eth"))
        await entry.settle()
        #expect(entry.state == .ready(Example.vitalik, ensName: "vitalik.eth"))
    }

    @Test func `a failed lookup and a missing name say different things`() async {
        let offline = entry(StubRPC { _ throws(RPCFailure) in throw .offline })
        offline.text = "vitalik.eth"
        await offline.settle()
        #expect(offline.state == .failed(RPCFailure.offline.localizedDescription))
        let missing = entry(StubRPC { _ in .string(ABI.encode([.bytes(ABI.encode([.address(.zero)])), .address(.zero)]).hex) })
        missing.text = "nobody.eth"
        await missing.settle()
        #expect(missing.state == .failed("“nobody.eth” has no Ethereum address."))
    }
}

@MainActor
struct ETHPriceModelTests {
    private func model(_ chain: FakeMainnet = FakeMainnet()) -> ETHPriceModel {
        let head = Date(timeIntervalSince1970: TimeInterval(FakeMainnet.time(of: chain.head)))
        return ETHPriceModel(connections: Connections(settings: SettingsStore(storage: InMemoryStorage()), makeRPC: { _, _ in chain.server() }), now: { head })
    }

    @Test func `looks up a time`() async {
        let model = model()
        await model.lookUp(FakeMainnet.time(of: 15_550_123)).value
        #expect(model.lookup.value?.price.perUnit == USD(2500))
        #expect(model.lookup.value?.block.number == 15_550_123)
    }

    @Test func `the last of two lookups wins`() async {
        let model = model()
        let first = model.lookUp(FakeMainnet.time(of: 15_550_123))
        let second = model.lookUp(FakeMainnet.time(of: 15_560_000))
        await first.value
        await second.value
        #expect(model.lookup.value?.block.number == 15_560_000)
    }

    @Test func `knows which times have a price`() {
        let model = model()
        #expect(model.problem(with: ETHPriceLimits.earliest) == nil)
        #expect(model.problem(with: ETHPriceLimits.earliest - 1) != nil)
        #expect(model.problem(with: FakeMainnet.time(of: 15_600_001)) != nil)
    }

    @Test func `a chart still loads when the first view to ask goes away`() async {
        let model = model()
        let first = Task { await model.loadChart() }
        let second = Task { await model.loadChart() }
        first.cancel()
        await second.value
        #expect(model.chart.value != nil)
    }

    @Test func `loads a chart for its range`() async throws {
        let model = model()
        model.range = .day
        await model.loadChart()
        let series = try #require(model.chart.value)
        #expect(series.points.count == 33)
        #expect(series.points.last?.block == 15_600_000)
        #expect(series.missing == 0)
    }
}
