import EthmetalKit
import SwiftUI

/// One asset: its price and where that's from, and exactly how much of it is where.
struct AssetView: View {
    let id: AssetLine.ID
    let wallet: Wallet.ID?
    @Environment(AppModel.self) private var model

    var body: some View {
        let summary = model.portfolio.summary(of: wallet.flatMap(model.store.wallet))
        Group {
            if let asset = summary.assets.first(where: { $0.id == id }) {
                ScrollView {
                    VStack(spacing: 16) {
                        overview(asset)
                        holdings(asset)
                        contracts(asset)
                    }
                    .padding(16)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
                .navigationTitle(asset.symbol)
            } else {
                EmptyState(title: summary.isLoading ? "Loading…" : "Not held any more", systemImage: "circle.dashed", message: summary.isLoading ? "Reading balances." : "No wallet you follow has this asset now.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func overview(_ asset: AssetLine) -> some View {
        Card(asset.name) {
            VStack(alignment: .leading, spacing: 12) {
                Text(asset.value.map(Units.dollars) ?? "No value")
                    .font(.mono(.title, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text("\(Units.exact(asset.amount, decimals: asset.decimals)) \(asset.symbol)")
                    .font(.mono(.footnote))
                    .textSelection(.enabled)
                Hairline()
                Fact("Price", asset.price.text)
                switch asset.price {
                case let .quote(quote): source(quote)
                case let .failed(message): NoticeRow(title: "Its price couldn't be loaded", detail: message)
                case .none: NoticeRow(title: "No reliable price", detail: "Neither the bundled sources nor DefiLlama have one that's recent and certain enough. It isn't in any total.")
                case .off: NoticeRow(title: "Token prices are off", detail: "Turn them on in Settings to value it.")
                case .loading: EmptyView()
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private func source(_ quote: PriceQuote) -> some View {
        switch quote.source {
        case let .uniswap(block): Fact("From", "Uniswap, read from Ethereum at block \(Units.grouped(block))")
        case .defiLlama: Fact("From", "DefiLlama")
        }
        Fact("Price time", Moment.text(quote.asOf))
    }

    private func holdings(_ asset: AssetLine) -> some View {
        Card("Where it is") {
            VStack(spacing: 0) {
                ForEach(asset.positions) { position in
                    if position.id != asset.positions.first?.id { Hairline() }
                    TwoSides(alignment: .firstTextBaseline, spacing: 5) {
                        Text(model.store.wallet(position.wallet)?.label ?? "Removed wallet").font(.mono(.footnote, weight: .semibold))
                        Tag(Chain.with(position.chain)?.name ?? position.chain.rawValue)
                    } trailing: {
                        Text(position.value.map(Units.dollars) ?? "No value").font(.mono(.footnote, weight: .medium))
                        Text("\(Units.exact(position.amount, decimals: position.asset.decimals)) \(position.asset.symbol)")
                            .font(.mono(.caption))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(16)
                }
            }
        }
    }

    @ViewBuilder
    private func contracts(_ asset: AssetLine) -> some View {
        let tokens = Dictionary(asset.positions.map { ($0.asset.id, $0.asset) }) { first, _ in first }.values.sorted { $0.id.rawValue < $1.id.rawValue }
        if tokens.contains(where: { $0.id.token != nil }) {
            Card("Contracts") {
                VStack(spacing: 0) {
                    ForEach(tokens) { token in
                        if let address = token.id.token, let chain = Chain.with(token.id.chain) {
                            if token.id != tokens.first?.id { Hairline() }
                            VStack(alignment: .leading, spacing: 8) {
                                Tag(chain.name)
                                AddressText(address: address)
                                Link(destination: chain.explorerURL(forToken: address)) {
                                    Label("View on \(chain.explorer.host() ?? "explorer")", systemImage: "arrow.up.right")
                                }
                                .font(.mono(.caption))
                                .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                        }
                    }
                }
            }
        }
    }
}
