import EthmetalKit
import SwiftUI

/// A token's symbol in a circle. Logos would come from a server that then learns what's held, so there
/// are none.
struct AssetIcon: View {
    let symbol: String
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 34

    var body: some View {
        Text(symbol == "ETH" ? "◆" : String(symbol.prefix(4)))
            .font(.mono(symbol == "ETH" ? .title3 : .caption2, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(4)
            .frame(width: side, height: side)
            .foregroundStyle(symbol == "ETH" ? Theme.background : .primary)
            .background(symbol == "ETH" ? Color.primary : Theme.fill, in: .circle)
            .accessibilityHidden(true)
    }
}

/// A small outlined word, such as a chain's name.
struct Tag: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.mono(.caption2, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .overlay(Theme.hairline, in: .rect(cornerRadius: 4).stroke(lineWidth: 1))
    }
}

/// How much of a whole something is.
struct ShareBar: View {
    let share: Double

    var body: some View {
        Theme.fill
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Color.primary.frame(width: proxy.size.width * min(max(share, 0), 1))
                }
            }
            .frame(height: 4)
            .clipShape(.capsule)
            .accessibilityHidden(true)
    }
}

enum Percent {
    /// "12.3%", or "<0.1%" for something small.
    static func text(_ share: Double) -> String {
        if share > 0, share < 0.001 { return "<0.1%" }
        return (share * 100).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US"))) + "%"
    }

    /// With a plus or minus sign, for a change.
    static func change(_ share: Double) -> String {
        (share * 100).formatted(.number.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false)).locale(Locale(identifier: "en_US"))) + "%"
    }
}
