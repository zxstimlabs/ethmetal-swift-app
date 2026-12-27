import Foundation
import Observation

/// Balances and prices for every wallet, loaded and kept in memory.
@MainActor
@Observable
public final class PortfolioModel {
    public private(set) var readings: [ReadingKey: ReadingState] = [:]
    public private(set) var prices: [AssetID: PriceState] = [:]
    /// ETH's price now. It values ether on every chain.
    public private(set) var ether: PriceState = .loading
    public private(set) var isRefreshing = false
    public private(set) var lastRefresh: Date?

    @ObservationIgnored private let store: PortfolioStore
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let connections: Connections
    @ObservationIgnored private let now: () -> Date
    /// Bumped by every refresh, so a slower, older one can't overwrite a newer one.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var refreshing: Task<Void, Never>?

    public init(store: PortfolioStore, settings: SettingsStore, connections: Connections, now: @escaping () -> Date = { .now }) {
        self.store = store
        self.settings = settings
        self.connections = connections
        self.now = now
    }

    // MARK: - What to show

    /// Everything, or one wallet.
    public func summary(of wallet: Wallet? = nil) -> PortfolioSummary {
        let wallets = wallet.map { [$0] } ?? store.wallets
        guard !wallets.isEmpty else { return .empty }
        return Valuation.summary(wallets: wallets, chains: settings.chains.map(\.id), readings: readings, prices: allPrices)
    }

    /// Token prices, with ether and its wrapped form on every chain at ETH's own price.
    private var allPrices: [AssetID: PriceState] {
        var all = prices
        for chain in Chain.all {
            all[.ether(on: chain.id)] = ether
            all[.token(chain.wrappedEther, on: chain.id)] = ether
        }
        return all
    }

    // MARK: - Loading

    /// Reads everything again. Failures stay with what failed; the rest is shown as it comes in.
    ///
    /// The work belongs to the model, not the caller: SwiftUI cancels a pull-to-refresh when its view
    /// is redrawn, which every answer that comes in does.
    public func refresh() async {
        generation += 1
        refreshing?.cancel()
        let task = Task { [generation] in await load(generation) }
        refreshing = task
        await task.value
    }

    private func load(_ generation: Int) async {
        let wallets = store.wallets
        let chains = settings.chains
        prune()
        guard !wallets.isEmpty else {
            isRefreshing = false
            return
        }

        isRefreshing = true
        for wallet in wallets {
            for chain in chains { readings[ReadingKey(address: wallet.address, chain: chain.id), default: ReadingState()].isLoading = true }
        }

        async let price: Void = refreshEther(generation)
        await withDiscardingTaskGroup { group in
            for chain in chains {
                group.addTask { await self.read(chain, wallets: wallets, generation: generation) }
            }
        }
        // Tokens found by a chain are priced once, after all chains are in.
        await refreshTokenPrices(generation)
        await price

        guard generation == self.generation else { return }
        isRefreshing = false
        lastRefresh = now()
    }

    /// Refreshes unless it was done in the last five minutes.
    public func refreshIfStale() async {
        if let lastRefresh, now().timeIntervalSince(lastRefresh) < 300 { return }
        guard !isRefreshing else { return }
        await refresh()
    }

    /// Drops what was read for addresses that aren't followed any more.
    private func prune() {
        let known = Set(store.wallets.map(\.address))
        readings = readings.filter { known.contains($0.key.address) }
    }

    private func read(_ chain: Chain, wallets: [Wallet], generation: Int) async {
        let tokens = TokenList.bundled.tokens(on: chain.id) + store.customTokens.filter { $0.id.chain == chain.id }
        let loader = BalanceLoader(rpc: connections.rpc(for: chain), chain: chain.id)
        let results = try? await loader.balances(of: wallets.map(\.address), tokens: tokens)
        guard generation == self.generation else { return }
        for wallet in wallets {
            let key = ReadingKey(address: wallet.address, chain: chain.id)
            guard readings[key] != nil else { continue }
            readings[key]?.isLoading = false
            // No results at all means a newer refresh took over, which was ruled out above.
            switch results?[wallet.address] {
            case let .success(balances): readings[key] = ReadingState(balances: balances)
            case let .failure(failure): readings[key]?.failure = failure.localizedDescription
            case nil: break
            }
        }
    }

    private func refreshEther(_ generation: Int) async {
        let result: PriceState
        do {
            let point = try await connections.ethPrice.latest()
            result = .quote(PriceQuote(price: point.price, source: .uniswap(block: point.block), asOf: point.date))
        } catch is CancellationError {
            return
        } catch {
            result = .failed(error.localizedDescription)
        }
        guard generation == self.generation else { return }
        // Unlike a balance, an old price isn't kept: it would make the total look current.
        ether = result
    }

    private func refreshTokenPrices(_ generation: Int) async {
        guard generation == self.generation else { return }
        let wrapped = Set(Chain.all.map { AssetID.token($0.wrappedEther, on: $0.id) })
        let held = readings.values.flatMap { $0.balances?.holdings ?? [] }.map(\.asset)
        let tokens = Array(Set(held.filter { $0.id.token != nil && !wrapped.contains($0.id) }))
        guard !tokens.isEmpty else {
            prices = [:]
            return
        }
        guard let source = connections.tokenPrices else {
            prices = Dictionary(tokens.map { ($0.id, .off) }) { $1 }
            return
        }
        let result: [AssetID: PriceState]
        do {
            let quotes = try await source.prices(of: tokens)
            result = Dictionary(tokens.map { token in (token.id, quotes[token.id].map(PriceState.quote) ?? .none) }) { $1 }
        } catch is CancellationError {
            return
        } catch {
            result = Dictionary(tokens.map { ($0.id, .failed(error.localizedDescription)) }) { $1 }
        }
        guard generation == self.generation else { return }
        prices = result
    }
}
