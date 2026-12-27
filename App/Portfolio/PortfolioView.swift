import EthmetalKit
import SwiftUI

/// Every wallet added up.
struct PortfolioView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation

    var body: some View {
        Group {
            if model.store.wallets.isEmpty {
                EmptyPortfolio()
            } else {
                HoldingsView(wallet: nil)
            }
        }
        .navigationTitle("Portfolio")
        .toolbar {
            RefreshButton()
            ToolbarItem(placement: .primaryAction) {
                Button("Add Wallet", systemImage: "plus") { navigation.isAddingWallet = true }
            }
        }
    }
}

private struct EmptyPortfolio: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation

    var body: some View {
        VStack {
            if let problem = model.store.problem {
                Card { NoticeRow(title: "Saved wallets not loaded", detail: problem).padding(16) }
                    .padding(16)
            }
            EmptyState(
                title: "No wallets yet",
                systemImage: "wallet.bifold",
                message: "Add an Ethereum address or ENS name to see what it holds on \(model.settings.chains.map(\.name).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))). ETHmetal only looks: it never asks for a private key or secret phrase."
            ) {
                Button("Add a wallet") { navigation.isAddingWallet = true }
                    .buttonStyle(.primary)
                    .frame(width: 220)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

struct RefreshButton: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if !model.store.wallets.isEmpty {
                Button { Task { await model.portfolio.refresh() } } label: {
                    if model.portfolio.isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(model.portfolio.isRefreshing)
                .help("Read balances and prices again")
                .accessibilityLabel(model.portfolio.isRefreshing ? "Refreshing" : "Refresh")
            }
        }
    }
}

/// What one wallet holds, or all of them: the total, what's missing from it, and every asset.
struct HoldingsView: View {
    let wallet: Wallet?
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    private var isWide: Bool { width >= 700 && !typeSize.isAccessibilitySize }

    var body: some View {
        let summary = model.portfolio.summary(of: wallet)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Header(wallet: wallet, summary: summary)
                if let problem = model.store.problem {
                    Card { NoticeRow(title: "Not everything was saved", detail: problem).padding(16) }
                }
                NoticeList(notices: summary.notices(names: names))
                AssetsCard(wallet: wallet, summary: summary, isWide: isWide)
                breakdown(summary)
                Text("Balances are of ether and \(TokenList.bundled.tokens.count + model.store.customTokens.count) known tokens. Others aren't shown: add one by its contract address in Settings.")
                    .font(.mono(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(isWide ? 24 : 16)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        #if os(iOS)
        .refreshable { await model.portfolio.refresh() }
        #endif
    }

    private var names: [Wallet.ID: String] {
        Dictionary(model.store.wallets.map { ($0.id, $0.label) }) { first, _ in first }
    }

    @ViewBuilder
    private func breakdown(_ summary: PortfolioSummary) -> some View {
        let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) : AnyLayout(VStackLayout(spacing: 16))
        if let total = summary.total, total > .zero {
            layout {
                if wallet == nil, model.store.wallets.count > 1 {
                    BreakdownCard(title: "By wallet", total: total, parts: model.store.wallets.map { wallet in
                        .init(name: wallet.label, value: model.portfolio.summary(of: wallet).total)
                    })
                }
                BreakdownCard(title: "By chain", total: total, parts: model.settings.chains.map { .init(name: $0.name, value: summary.value(on: $0.id)) })
            }
        }
    }
}

private struct Header: View {
    let wallet: Wallet?
    let summary: PortfolioSummary
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(wallet == nil ? "Total of \(model.store.wallets.count) \(model.store.wallets.count == 1 ? "wallet" : "wallets")" : "Total")
                .font(.mono(.footnote))
                .foregroundStyle(.secondary)
            total
            HStack(spacing: 8) {
                if !summary.gaps.isEmpty { Tag("Incomplete") }
                Text(status)
                    .font(.mono(.caption))
                    .foregroundStyle(.secondary)
            }
            if let wallet {
                HStack(spacing: 12) {
                    AddressText(address: wallet.address)
                    CopyButton(text: wallet.address.checksummed)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                }
                .padding(.top, 6)
                if let name = wallet.ensName {
                    Text("Added as \(name)")
                        .font(.mono(.caption))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var total: some View {
        if let total = summary.total {
            Text(Units.dollars(total))
                .font(.mono(.largeTitle, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityIdentifier("total")
        } else {
            Text(summary.isLoading ? "Loading…" : "Unknown")
                .font(.mono(.largeTitle, weight: .bold))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("total")
        }
    }

    private var status: String {
        if summary.isLoading { return summary.total == nil ? "Reading balances and prices" : "So far. Still loading the rest" }
        guard let asOf = summary.asOf else { return "Nothing could be read" }
        let isStale = summary.gaps.contains { if case .chain(_, _, _, since: .some) = $0 { true } else { false } }
        return "\(isStale ? "Oldest balance from" : "As of") \(Moment.text(asOf))"
    }
}

private struct BreakdownCard: View {
    struct Part: Identifiable {
        let name: String
        let value: USD?
        var id: String { name }
    }

    let title: String
    let total: USD
    let parts: [Part]
    @ScaledMetric(relativeTo: .footnote) private var shareWidth: CGFloat = 54

    var body: some View {
        Card(title) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    let share = (part.value ?? .zero).share(of: total)
                    VStack(alignment: .leading, spacing: 6) {
                        TwoSides(alignment: .firstTextBaseline) {
                            Text(part.name).lineLimit(1)
                        } trailing: {
                            HStack {
                                Text(part.value.map(Units.dollars) ?? "Unknown")
                                Text(part.value == nil ? "" : Percent.text(share))
                                    .foregroundStyle(.secondary)
                                    .frame(width: shareWidth, alignment: .trailing)
                            }
                            .lineLimit(1)
                        }
                        .font(.mono(.footnote))
                        ShareBar(share: share)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16)
        }
    }
}

#if DEBUG
#Preview {
    let model = AppModel(storage: DemoNetwork.storage()) { DemoNetwork.connections(settings: $0) }
    NavigationStack { PortfolioView() }
        .environment(model)
        .environment(Navigation())
        .task { await model.portfolio.refresh() }
}
#endif
