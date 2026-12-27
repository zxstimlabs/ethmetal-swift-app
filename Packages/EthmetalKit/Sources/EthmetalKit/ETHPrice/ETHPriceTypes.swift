import BigInt
import Foundation

/// What a pool held at a block.
public enum PoolReading: Hashable, Sendable {
    case v3(sqrtPriceX96: BigUInt, tick: Int, liquidity: BigUInt)
    case v2(usdc: BigUInt, weth: BigUInt)
    case v1(usdc: BigUInt, ether: BigUInt)

    /// Too little USDC for its price to mean much. Uniswap v3's pool is always deep.
    public var isThin: Bool {
        switch self {
        case .v3: false
        case let .v2(usdc, _), let .v1(usdc, _): usdc < ETHPriceLimits.thinPoolUSDC
        }
    }

    /// USDC for one ETH, or why there's no usable price.
    func price() throws(UnusablePool) -> Price {
        switch self {
        case let .v3(sqrtPriceX96, _, liquidity):
            guard let price = PoolMath.price(sqrtPriceX96: sqrtPriceX96) else { throw UnusablePool(reason: "not initialized at this block") }
            guard liquidity > 0 else { throw UnusablePool(reason: "no liquidity in range at this block") }
            return price
        case let .v2(usdc, ether), let .v1(usdc, ether):
            guard usdc > 0, let price = PoolMath.price(usdc: usdc, ether: ether) else { throw UnusablePool(reason: "empty at this block") }
            return price
        }
    }
}

/// The pool exists but has no price at the block, so the next pool is tried.
struct UnusablePool: Error, Hashable {
    let reason: String
}

/// Where a pool's values came from.
public enum PriceOrigin: Hashable, Sendable {
    /// The contract's state after the block.
    case state
    /// The last Swap or Sync event at or before the block, for servers without old state.
    case event(name: String, block: Int, transaction: Data)
}

/// The average price over the last 30 minutes, from the pool's own oracle.
public enum AveragePrice: Hashable, Sendable {
    case available(Price, meanTick: Int)
    case unavailable(String)

    static let window = 1800
}

public struct SkippedPool: Hashable, Sendable {
    public let pool: Pool
    public let reason: String
}

/// ETH's price at one moment, and everything it was worked out from.
public struct ETHPriceResult: Hashable, Sendable {
    /// The time asked for, in Unix seconds.
    public let target: Int
    /// The last block at or before it. The price is the one after this block.
    public let block: BlockHeader
    /// The time was at or after the newest block.
    public let isHead: Bool
    public let probes: Int
    public let pool: Pool
    public let reading: PoolReading
    public let origin: PriceOrigin
    public let price: Price
    /// Only Uniswap v3 has one.
    public let average: AveragePrice?
    public let skipped: [SkippedPool]
    public let duration: Duration
}

/// One point of a chart.
public struct PricePoint: Hashable, Sendable, Identifiable {
    public let block: Int
    public let timestamp: Int
    public let pool: Pool.Kind
    public let price: Price
    public let reading: PoolReading

    public var id: Int { block }
    public var date: Date { Date(timeIntervalSince1970: TimeInterval(timestamp)) }
}

public struct PriceSeries: Hashable, Sendable {
    public let points: [PricePoint]
    /// Samples left out because the server has no state that old.
    public let missing: Int
    public let duration: Duration
}

public enum PriceProgress: Hashable, Sendable {
    case findingBlock(probes: Int)
    case reading(Pool)
    case readingEvents(Pool)
}

public struct ETHPriceError: LocalizedError, Hashable, Sendable {
    public let message: String
    public let hint: String?

    public init(_ message: String, hint: String? = nil) {
        self.message = message
        self.hint = hint
    }

    public var errorDescription: String? { message }
}
