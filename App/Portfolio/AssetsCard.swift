import EthmetalKit
import SwiftUI

/// Every asset held. Wide, it's a table; narrow, a list.
struct AssetsCard: View {
    let wallet: Wallet?
    let summary: PortfolioSummary
    let isWide: Bool
    @State private var showsSmall = false

    /// Priced at under a dollar. They're folded away but always counted.
    private static let small = USD(1)

    var body: some View {
        let small = summary.assets.filter { $0.value.map { $0 < Self.small } ?? false }
        let main = summary.assets.filter { asset in !small.contains { $0.id == asset.id } }
        let folds = !main.isEmpty && small.count > 2
        let shown = showsSmall || !folds ? summary.assets : main

        Card("Assets") {
            if summary.assets.isEmpty {
                Text(message)
                    .font(.mono(.footnote))
                    .foregroundStyle(.secondary)
                    .padding(16)
            } else {
                VStack(spacing: 0) {
                    if isWide { Columns.header; Hairline() }
                    ForEach(shown) { asset in
                        if asset.id != shown.first?.id { Hairline().padding(.leading, isWide ? 0 : 62) }
                        NavigationLink(value: Navigation.Route.asset(asset.id, wallet: wallet?.id)) {
                            AssetRow(asset: asset, total: summary.total, isWide: isWide)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("asset-\(asset.symbol)")
                    }
                    if folds {
                        Hairline()
                        Button(showsSmall ? "Hide assets under $1" : "Show \(small.count) more under $1") {
                            withAnimation { showsSmall.toggle() }
                        }
                        .buttonStyle(.plain)
                        .font(.mono(.footnote))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                    }
                }
            }
        }
    }

    private var message: String {
        if summary.isLoading { return "Reading balances…" }
        return summary.gaps.isEmpty ? "Nothing here yet." : "Nothing could be shown. See above."
    }
}

/// The table's columns, so the header and the rows line up.
private enum Columns {
    static let price: CGFloat = 120
    static let amount: CGFloat = 170
    static let value: CGFloat = 140
    static let share: CGFloat = 70

    static var header: some View {
        HStack(spacing: 12) {
            Text("Asset").frame(maxWidth: .infinity, alignment: .leading)
            Text("Price").frame(width: price, alignment: .trailing)
            Text("Amount").frame(width: amount, alignment: .trailing)
            Text("Value").frame(width: value, alignment: .trailing)
            Text("Share").frame(width: share, alignment: .trailing)
        }
        .font(.mono(.caption))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityHidden(true)
    }
}

private struct AssetRow: View {
    let asset: AssetLine
    let total: USD?
    let isWide: Bool

    var body: some View {
        HStack(spacing: 12) {
            AssetIcon(symbol: asset.symbol)
            if isWide { wide } else { narrow }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var wide: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(asset.symbol).font(.mono(.callout, weight: .semibold))
                ForEach(asset.chains, id: \.self) { Tag(Chain.with($0)?.name ?? $0.rawValue) }
            }
            Text(name).font(.mono(.caption)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        Group {
            Text(price).frame(width: Columns.price, alignment: .trailing)
            Text(amount).frame(width: Columns.amount, alignment: .trailing)
            Text(value).fontWeight(asset.value == nil ? nil : .medium).frame(width: Columns.value, alignment: .trailing)
            Text(share).foregroundStyle(.secondary).frame(width: Columns.share, alignment: .trailing)
        }
        .font(.mono(.footnote))
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private var narrow: some View {
        TwoSides(alignment: .firstTextBaseline) {
            Text(asset.symbol).font(.mono(.callout, weight: .semibold))
            Text(price).font(.mono(.caption)).foregroundStyle(.secondary)
        } trailing: {
            Text(value).font(.mono(.callout, weight: .medium))
            Text("\(amount) \(asset.symbol)").font(.mono(.caption)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private var name: String { asset.isListed ? asset.name : "\(asset.name) (added by you)" }
    private var amount: String { Units.short(asset.amount, decimals: asset.decimals) }
    private var price: String { asset.price.text }
    private var value: String { asset.value.map(Units.dollars) ?? (asset.price == .loading ? "…" : "No value") }

    private var share: String {
        guard let value = asset.value, let total, total > .zero else { return "—" }
        return Percent.text(value.share(of: total))
    }
}

extension PriceState {
    var text: String {
        switch self {
        case .loading: "…"
        case let .quote(quote): Units.price(quote.price)
        case .none: "No price"
        case .off: "Prices off"
        case .failed: "Price failed"
        }
    }
}
