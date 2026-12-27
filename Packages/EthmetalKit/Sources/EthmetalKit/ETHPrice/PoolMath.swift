import BigInt
import Foundation

/// Prices from pool state, in USDC for one ETH. All integers, with 18 decimals.
enum PoolMath {
    static let priceDecimals = 18
    private static let priceScale = BigUInt(10).power(priceDecimals)
    /// USDC has 6 decimals and WETH 18, so raw ratios are off by this.
    private static let decimalsGap = BigUInt(10).power(12)
    private static let q192 = BigUInt(1) << 192

    /// Uniswap v3 keeps `sqrt(WETH per USDC) · 2⁹⁶` in raw units, so ETH in USDC is
    /// `10¹² · 2¹⁹² / sqrtPriceX96²`.
    static func price(sqrtPriceX96: BigUInt) -> Price? {
        guard sqrtPriceX96 > 0 else { return nil }
        return Price(digits: decimalsGap * q192 * priceScale / (sqrtPriceX96 * sqrtPriceX96), scale: priceDecimals)
    }

    /// Uniswap v1 and v2 keep the product of their reserves constant, so the price is their ratio.
    static func price(usdc: BigUInt, ether: BigUInt) -> Price? {
        guard ether > 0 else { return nil }
        return Price(digits: usdc * decimalsGap * priceScale / ether, scale: priceDecimals)
    }

    // MARK: - Ticks

    static let ticks = -887_272 ... 887_272
    private static let maxUInt256 = (BigUInt(1) << 256) - 1

    /// `2¹²⁸ / sqrt(1.0001^(2^k))` for bit k of the tick, from Uniswap v3's TickMath.
    private static let factors: [BigUInt] = [
        "fffcb933bd6fad37aa2d162d1a594001", "fff97272373d413259a46990580e213a",
        "fff2e50f5f656932ef12357cf3c7fdcc", "ffe5caca7e10e4e61c3624eaa0941cd0",
        "ffcb9843d60f6159c9db58835c926644", "ff973b41fa98c081472e6896dfb254c0",
        "ff2ea16466c96a3843ec78b326b52861", "fe5dee046a99a2a811c461f1969c3053",
        "fcbe86c7900a88aedcffc83b479aa3a4", "f987a7253ac413176f2b074cf7815e54",
        "f3392b0822b70005940c7a398e4b70f3", "e7159475a2c29b7443b29c7fa6e889d9",
        "d097f3bdfd2022b8845ad8f792aa5825", "a9f746462d870fdf8a65dc1f90e061e5",
        "70d869a156d2a1b890bb3df62baf32f7", "31be135f97d08fd981231505542fcfa6",
        "9aa508b5b7a84e1c677de54f3e99bc9", "5d6af8dedb81196699c329225ee604",
        "2216e584f5fa1ea926041bedfe98", "48a170391f7dc42444e8fa2",
    ].map { BigUInt($0, radix: 16)! }

    /// `sqrt(1.0001^tick) · 2⁹⁶`, bit for bit what the pool computes.
    static func sqrtRatio(atTick tick: Int) -> BigUInt? {
        guard ticks.contains(tick) else { return nil }
        let magnitude = abs(tick)
        var ratio = magnitude & 1 == 1 ? factors[0] : BigUInt(1) << 128
        for bit in 1 ..< factors.count where magnitude & (1 << bit) != 0 {
            ratio = (ratio * factors[bit]) >> 128
        }
        if tick > 0 { ratio = maxUInt256 / ratio }
        // From 128 fractional bits to 96, rounding up as the contract does.
        let (quotient, remainder) = ratio.quotientAndRemainder(dividingBy: BigUInt(1) << 32)
        return remainder == 0 ? quotient : quotient + 1
    }

    /// The mean tick between two readings of the pool's running total, rounded down as Uniswap's
    /// OracleLibrary does.
    static func meanTick(from start: BigInt, to end: BigInt, seconds: Int) -> Int? {
        let delta = end - start
        let (quotient, remainder) = delta.quotientAndRemainder(dividingBy: BigInt(seconds))
        return Int(exactly: remainder < 0 ? quotient - 1 : quotient)
    }
}
