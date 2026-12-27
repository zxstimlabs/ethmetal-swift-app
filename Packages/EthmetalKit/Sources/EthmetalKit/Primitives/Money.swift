import BigInt
import Foundation

/// A US dollar amount, held exactly as a whole number of 10⁻¹⁸ dollars. Never a floating-point number.
public struct USD: Hashable, Comparable, Sendable {
    public static let decimals = 18
    static let unit = BigInt(10).power(decimals)

    public let scaled: BigInt

    public init(scaled: BigInt) {
        self.scaled = scaled
    }

    public init(_ dollars: Int) {
        scaled = BigInt(dollars) * Self.unit
    }

    public static let zero = USD(0)

    public static func < (lhs: USD, rhs: USD) -> Bool { lhs.scaled < rhs.scaled }
    public static func + (lhs: USD, rhs: USD) -> USD { USD(scaled: lhs.scaled + rhs.scaled) }
    public static func - (lhs: USD, rhs: USD) -> USD { USD(scaled: lhs.scaled - rhs.scaled) }
    public static func += (lhs: inout USD, rhs: USD) { lhs = lhs + rhs }

    /// This amount's part of `total`, for drawing a bar or a percentage. Only for display.
    public func share(of total: USD) -> Double {
        guard total.scaled > 0 else { return 0 }
        return Double(Int(scaled * 1_000_000 / total.scaled)) / 1_000_000
    }
}

/// Dollars for one whole unit of an asset, as an exact decimal: `digits` / 10^`scale`. Token prices
/// run from a hundred thousand dollars to a trillionth of a cent, so the scale isn't fixed.
public struct Price: Hashable, Sendable {
    public let digits: BigUInt
    public let scale: Int

    public init(digits: BigUInt, scale: Int) {
        self.digits = digits
        self.scale = scale
    }

    /// A plain decimal such as "1976.4994" or "0.0000037618". Nil for anything else.
    public init?(decimal text: String) {
        let parts = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let fraction = parts.count == 2 ? parts[1] : ""
        guard let whole = parts.first, !whole.isEmpty, parts.count == 1 || !fraction.isEmpty,
              (whole + fraction).utf8.allSatisfy({ (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) }),
              let digits = BigUInt(String(whole + fraction))
        else { return nil }
        self.init(digits: digits, scale: fraction.count)
    }

    public var isZero: Bool { digits == 0 }

    /// What `amount`, in the asset's smallest unit, is worth. Rounds down past 10⁻¹⁸ dollars.
    public func value(of amount: BigUInt, decimals: Int) -> USD {
        let numerator = BigInt(amount * digits) * USD.unit
        return USD(scaled: numerator / BigInt(10).power(decimals + scale))
    }

    /// The price of one whole unit.
    public var perUnit: USD { value(of: 1, decimals: 0) }

    /// For plotting only.
    public var approximate: Double {
        Double(description) ?? 0
    }
}

extension Price: CustomStringConvertible {
    /// The exact decimal, with trailing zeros dropped.
    public var description: String { Units.format(digits, decimals: scale) }
}
