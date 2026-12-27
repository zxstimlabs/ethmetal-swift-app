import BigInt
import Foundation

/// How reading one address on one chain is going.
public struct ReadingState: Hashable, Sendable {
    /// The last good answer. It stays after a later read fails, with its own time.
    public var balances: ChainBalances?
    /// Why the last read failed. Nil while the last one worked.
    public var failure: String?
    public var isLoading: Bool

    public init(balances: ChainBalances? = nil, failure: String? = nil, isLoading: Bool = false) {
        self.balances = balances
        self.failure = failure
        self.isLoading = isLoading
    }
}

/// What's known of an asset's price.
public enum PriceState: Hashable, Sendable {
    case loading
    case quote(PriceQuote)
    /// Nobody asked has a price for it, or none good enough.
    case none
    /// Prices are turned off.
    case off
    case failed(String)

    public var quote: PriceQuote? { if case let .quote(quote) = self { quote } else { nil } }
}

/// One address's amount of one asset, with what it's worth if there's a price.
public struct Position: Hashable, Sendable, Identifiable {
    public let wallet: Wallet.ID
    public let asset: Asset
    public let amount: BigUInt
    public let price: PriceState
    public let value: USD?

    public var id: String { "\(wallet.uuidString)/\(asset.id.rawValue)" }
    public var chain: ChainID { asset.id.chain }
}

/// Something the total leaves out, or isn't sure of. A total is only complete without any.
public enum Gap: Hashable, Sendable, Identifiable {
    /// A chain couldn't be read. With `since`, older balances from then are counted instead;
    /// without, nothing of the chain is.
    case chain(ChainID, wallet: Wallet.ID, message: String, since: Date?)
    /// Tokens that didn't answer, so may or may not be held.
    case unreadable([Asset], wallet: Wallet.ID)
    /// Held, but there's no price to value it with.
    case unpriced(Asset, PriceState)

    public var id: Self { self }
}

/// The same asset added up over addresses and chains.
public struct AssetLine: Hashable, Sendable, Identifiable {
    public let id: String
    public let symbol: String
    public let name: String
    /// The positions behind it, the most valuable first.
    public let positions: [Position]
    public let amount: BigUInt
    public let decimals: Int
    /// Nil when any of it has no price.
    public let value: USD?
    public let price: PriceState

    public var chains: [ChainID] {
        Chain.all.map(\.id).filter { id in positions.contains { $0.chain == id } }
    }

    public var isListed: Bool { positions.allSatisfy(\.asset.isListed) }
}

/// Holdings with values, and everything that's missing from them. It's worked out from scratch from
/// what was loaded, so it can't drift from it.
public struct PortfolioSummary: Hashable, Sendable {
    public let positions: [Position]
    public let assets: [AssetLine]
    /// The sum of every position with a value. Nil when there's something but none of it has a value,
    /// or nothing could be read: an unknown total isn't zero.
    public let total: USD?
    public let gaps: [Gap]
    /// Some of it has never been read yet, so the total isn't final.
    public let isLoading: Bool
    /// The oldest of the balances counted.
    public let asOf: Date?
    /// Chains where something hasn't been read or has no value, so finding no value there isn't zero.
    let unsettled: Set<ChainID>

    public var isComplete: Bool { gaps.isEmpty && !isLoading }

    /// What's on one chain, from what has a value. Nil when nothing there does, unless it's known to be
    /// empty.
    public func value(on chain: ChainID) -> USD? {
        let values = positions.filter { $0.chain == chain }.compactMap(\.value)
        return values.isEmpty && unsettled.contains(chain) ? nil : values.reduce(.zero, +)
    }

    public static let empty = PortfolioSummary(positions: [], assets: [], total: .zero, gaps: [], isLoading: false, asOf: nil, unsettled: [])
}

/// Readings belong to an address, not a wallet, so changing a wallet's address can't leave the old
/// one's balances showing.
public struct ReadingKey: Hashable, Sendable {
    public let address: Address
    public let chain: ChainID

    public init(address: Address, chain: ChainID) {
        self.address = address
        self.chain = chain
    }
}

public enum Valuation {
    /// Values what `wallets` hold on `chains`.
    public static func summary(
        wallets: [Wallet],
        chains: [ChainID],
        readings: [ReadingKey: ReadingState],
        prices: [AssetID: PriceState]
    ) -> PortfolioSummary {
        var positions: [Position] = []
        var gaps: [Gap] = []
        var isLoading = false
        var asOf: Date?
        var unsettled: Set<ChainID> = []

        for wallet in wallets {
            for chain in chains {
                let state = readings[ReadingKey(address: wallet.address, chain: chain)] ?? ReadingState(isLoading: true)
                if let message = state.failure, !state.isLoading || state.balances != nil {
                    gaps.append(.chain(chain, wallet: wallet.id, message: message, since: state.balances?.asOf))
                }
                guard let balances = state.balances else {
                    unsettled.insert(chain)
                    if state.failure == nil || state.isLoading { isLoading = true }
                    continue
                }
                asOf = min(asOf ?? balances.asOf, balances.asOf)
                if !balances.unreadable.isEmpty { gaps.append(.unreadable(balances.unreadable, wallet: wallet.id)) }
                for holding in balances.holdings where holding.amount > 0 {
                    let price = prices[holding.asset.id] ?? .loading
                    positions.append(Position(
                        wallet: wallet.id,
                        asset: holding.asset,
                        amount: holding.amount,
                        price: price,
                        value: price.quote?.price.value(of: holding.amount, decimals: holding.asset.decimals)
                    ))
                }
            }
        }

        var unpriced: Set<AssetID> = []
        for position in positions where position.value == nil {
            unsettled.insert(position.chain)
            if position.price == .loading {
                isLoading = true
            } else if unpriced.insert(position.asset.id).inserted {
                gaps.append(.unpriced(position.asset, position.price))
            }
        }

        let values = positions.compactMap(\.value)
        let hasUnread = gaps.contains { if case .chain(_, _, _, since: nil) = $0 { true } else { false } }
        let isUnknown = values.isEmpty && (hasUnread || !positions.isEmpty || isLoading)
        return PortfolioSummary(
            positions: positions.sorted(by: isBefore),
            assets: lines(of: positions),
            total: isUnknown ? nil : values.reduce(.zero, +),
            gaps: gaps,
            isLoading: isLoading,
            asOf: asOf,
            unsettled: unsettled
        )
    }

    /// The most valuable first, then what has no value, by symbol.
    private static func isBefore(_ lhs: Position, _ rhs: Position) -> Bool {
        order(lhs.value, lhs.asset.symbol, lhs.id, rhs.value, rhs.asset.symbol, rhs.id)
    }

    private static func order(_ value: USD?, _ symbol: String, _ id: String, _ otherValue: USD?, _ otherSymbol: String, _ otherID: String) -> Bool {
        switch (value, otherValue) {
        case let (value?, other?) where value != other: value > other
        case (_?, nil): true
        case (nil, _?): false
        default: symbol.lowercased() != otherSymbol.lowercased() ? symbol.lowercased() < otherSymbol.lowercased() : id < otherID
        }
    }

    private static func lines(of positions: [Position]) -> [AssetLine] {
        var groups: [String: [Position]] = [:]
        for position in positions {
            groups[position.asset.group ?? position.asset.id.rawValue, default: []].append(position)
        }
        return groups
            .flatMap { id, positions in haveOnePrice(positions) ? [(id, positions)] : split(positions) }
            .map { line(id: $0, positions: $1) }
            .sorted { order($0.value, $0.symbol, $0.id, $1.value, $1.symbol, $1.id) }
    }

    /// Whether prices within a group agree, give or take 5%. A bridged token that lost its peg isn't
    /// the same asset any more, whatever the list says.
    private static func haveOnePrice(_ positions: [Position]) -> Bool {
        let prices = positions.compactMap { $0.price.quote?.price.perUnit }
        guard let low = prices.min(), let high = prices.max() else { return true }
        return high.scaled * 100 <= low.scaled * 105
    }

    private static func split(_ positions: [Position]) -> [(String, [Position])] {
        Dictionary(grouping: positions, by: \.asset.id.rawValue).map { ($0, $1) }
    }

    private static func line(id: String, positions: [Position]) -> AssetLine {
        let positions = positions.sorted(by: isBefore)
        // The same token can have other decimals on another chain, so add up in the finest unit.
        let decimals = positions.map(\.asset.decimals).max() ?? 0
        let amount = positions.reduce(BigUInt(0)) { $0 + $1.amount * BigUInt(10).power(decimals - $1.asset.decimals) }
        let values = positions.compactMap(\.value)
        // Name it after its oldest home: Ethereum's token before a bridged one's.
        let chains = Chain.all.map(\.id)
        let first = positions.min { (chains.firstIndex(of: $0.chain) ?? .max) < (chains.firstIndex(of: $1.chain) ?? .max) } ?? positions[0]
        return AssetLine(
            id: id,
            symbol: first.asset.symbol,
            name: first.asset.name,
            positions: positions,
            amount: amount,
            decimals: decimals,
            value: values.count == positions.count ? values.reduce(.zero, +) : nil,
            price: positions.first { $0.value == nil }?.price ?? first.price
        )
    }
}
