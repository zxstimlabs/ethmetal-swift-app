import EthmetalKit
import SwiftUI

/// The list of wallets, on the iPhone.
struct WalletsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation
    @State private var refusal: String?

    var body: some View {
        List {
            if let refusal { NoticeRow(title: "Couldn't change the order", detail: refusal) }
            ForEach(model.store.wallets) { wallet in
                NavigationLink(value: Navigation.Route.wallet(wallet.id)) { WalletRow(wallet: wallet) }
                    .swipeActions {
                        Button("Remove", role: .destructive) { navigation.removing = wallet }
                        Button("Edit") { navigation.editing = wallet }
                    }
                    .contextMenu { WalletActions(wallet: wallet) }
            }
            .onMove { offsets, destination in
                do { try model.store.moveWallets(from: offsets, to: destination) } catch { refusal = error.localizedDescription }
            }
        }
        .listStyle(.plain)
        .overlay {
            if model.store.wallets.isEmpty {
                EmptyState(title: "No wallets yet", systemImage: "wallet.bifold", message: "Add an Ethereum address or ENS name to follow it.") {
                    Button("Add a wallet") { navigation.isAddingWallet = true }
                        .buttonStyle(.primary)
                        .frame(width: 220)
                }
            }
        }
        .navigationTitle("Wallets")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Wallet", systemImage: "plus") { navigation.isAddingWallet = true }
            }
        }
        #if os(iOS)
        .refreshable { await model.portfolio.refresh() }
        #endif
    }
}

private struct WalletRow: View {
    let wallet: Wallet
    @Environment(AppModel.self) private var model

    var body: some View {
        let summary = model.portfolio.summary(of: wallet)
        VStack(alignment: .leading, spacing: 6) {
            TwoSides(alignment: .firstTextBaseline, spacing: 6) {
                Text(wallet.label).font(.mono(.callout, weight: .semibold))
            } trailing: {
                HStack {
                    if !summary.gaps.isEmpty { Tag("Incomplete") }
                    Text(summary.total.map(Units.dollars) ?? (summary.isLoading ? "Loading…" : "Unknown"))
                        .font(.mono(.callout, weight: .medium))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Text(wallet.address.checksummed)
                .font(.mono(.caption))
                .foregroundStyle(.secondary)
                .wholeAddress()
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// What can be done with a wallet, for its menus.
struct WalletActions: View {
    let wallet: Wallet
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation

    var body: some View {
        Button("Edit…", systemImage: "pencil") { navigation.editing = wallet }
        Button("Copy Address", systemImage: "doc.on.doc") { Clipboard.copy(wallet.address.checksummed) }
        ForEach(model.settings.chains) { chain in
            Link(destination: chain.explorerURL(for: wallet.address)) {
                Label("View on \(chain.explorer.host() ?? chain.name)", systemImage: "arrow.up.right")
            }
        }
        Divider()
        Button("Remove…", systemImage: "trash", role: .destructive) { navigation.removing = wallet }
    }
}

struct WalletView: View {
    let id: Wallet.ID
    @Environment(AppModel.self) private var model

    var body: some View {
        if let wallet = model.store.wallet(id) {
            HoldingsView(wallet: wallet)
                .navigationTitle(wallet.label)
                .toolbar {
                    RefreshButton()
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Wallet", systemImage: "ellipsis.circle") { WalletActions(wallet: wallet) }
                            .accessibilityIdentifier("wallet-menu")
                    }
                }
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
        } else {
            EmptyState(title: "Wallet removed", systemImage: "wallet.bifold", message: "It isn't followed any more.")
        }
    }
}
