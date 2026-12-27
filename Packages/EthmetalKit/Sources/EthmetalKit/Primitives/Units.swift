import BigInt
import Foundation

/// Amounts as text. Everything works on integers, so nothing is lost to rounding on the way, and
/// everything uses the same English separators, since the app is in English.
public enum Units {
    /// The exact amount: 1500000000000000000 with 18 decimals is "1.5". Trailing zeros are dropped.
    public static func format(_ value: BigUInt, decimals: Int) -> String {
        let (whole, fraction) = split(value, decimals: decimals)
        let trimmed = trimZeros(fraction)
        return trimmed.isEmpty ? whole : "\(whole).\(trimmed)"
    }

    /// Every digit, with separators in the whole part: "8,250.4".
    public static func exact(_ value: BigUInt, decimals: Int) -> String {
        let parts = format(value, decimals: decimals).split(separator: ".")
        let whole = grouped(BigUInt(parts[0]) ?? 0)
        return parts.count > 1 ? "\(whole).\(parts[1])" : whole
    }

    /// A short amount for a list: grouped, and cut to `digits` significant decimals. It rounds down,
    /// so a balance is never overstated, and an amount too small to show reads "<0.000001".
    public static func short(_ value: BigUInt, decimals: Int, digits: Int = 6) -> String {
        let (whole, fraction) = split(value, decimals: decimals)
        // A big holding doesn't need six decimals: keep about `digits` + 2 figures in all, but at
        // least two decimals.
        let kept = whole == "0" ? digits : max(2, min(digits, digits + 2 - whole.count))
        let trimmed = trimZeros(String(fraction.prefix(kept)))
        if whole == "0", trimmed.isEmpty, value > 0 {
            return "<0." + String(repeating: "0", count: kept - 1) + "1"
        }
        return trimmed.isEmpty ? group(whole) : "\(group(whole)).\(trimmed)"
    }

    /// "$1,234.57": to the nearest cent. A positive amount under half a cent reads "<$0.01".
    public static func dollars(_ value: USD) -> String {
        let cent = USD.unit / 100
        let magnitude = value.scaled.magnitude
        let sign = value.scaled < 0 ? "-" : ""
        let cents = (magnitude + cent.magnitude / 2) / cent.magnitude
        if cents == 0, magnitude > 0 { return "<$0.01" }
        let (whole, fraction) = split(cents, decimals: 2)
        return "\(sign)$\(group(whole)).\(fraction)"
    }

    /// A unit price: to the cent from a dollar up, and to four significant figures below, so a token
    /// worth $0.0000037618 doesn't read as nothing.
    public static func price(_ price: Price) -> String {
        guard !price.isZero else { return "$0" }
        let (whole, fraction) = split(price.digits, decimals: price.scale)
        if whole != "0" { return dollars(price.perUnit) }
        let zeros = fraction.prefix { $0 == "0" }.count
        let keep = zeros + 4
        guard fraction.count > keep else { return "$0.\(fraction)" }
        // Round half up at the last figure kept.
        let divisor = BigUInt(10).power(price.scale - keep)
        let rounded = (price.digits + divisor / 2) / divisor
        let (roundedWhole, roundedFraction) = split(rounded, decimals: keep)
        let trimmed = trimZeros(roundedFraction)
        return "$" + roundedWhole + "." + trimmed.padding(toLength: max(2, trimmed.count), withPad: "0", startingAt: 0)
    }

    /// "26,712,345".
    public static func grouped(_ value: some BinaryInteger) -> String {
        group(String(value))
    }

    private static func split(_ value: BigUInt, decimals: Int) -> (whole: String, fraction: String) {
        let text = String(value)
        guard decimals > 0 else { return (text, "") }
        let padded = String(repeating: "0", count: max(0, decimals + 1 - text.count)) + text
        return (String(padded.dropLast(decimals)), String(padded.suffix(decimals)))
    }

    private static func trimZeros(_ fraction: String) -> String {
        var fraction = Substring(fraction)
        while fraction.last == "0" { fraction.removeLast() }
        return String(fraction)
    }

    private static func group(_ digits: String) -> String {
        var text = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index).isMultiple(of: 3), text != "-" { text.append(",") }
            text.append(digit)
        }
        return text
    }
}
