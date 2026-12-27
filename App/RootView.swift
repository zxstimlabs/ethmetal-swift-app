import EthmetalKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation
    @Environment(\.scenePhase) private var scenePhase
    @State private var refusal: String?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var isTabs: Bool { sizeClass == .compact }
    #else
    private let isTabs = false
    #endif

    /// What decides which balances and prices are read. A change to any of it reads them again.
    private struct Request: Hashable {
        let addresses: [Address]
        let tokens: [AssetID]
        let settings: AppSettings
    }

    var body: some View {
        @Bindable var navigation = navigation
        Group {
            if isTabs { TabsRoot() } else { SidebarRoot() }
        }
        .font(.mono())
        .onChange(of: isTabs, initial: true) { navigation.adapt(toTabs: isTabs) }
        .sheet(isPresented: $navigation.isAddingWallet) { WalletEditor(wallet: nil, connections: model.connections) }
        .sheet(item: $navigation.editing) { WalletEditor(wallet: $0, connections: model.connections) }
        .alert("Remove “\(navigation.removing?.label ?? "")”?", isPresented: isPresent($navigation.removing), presenting: navigation.removing) { wallet in
            Button("Remove", role: .destructive) { remove(wallet) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("ETHmetal stops following this address. The wallet itself and what's in it aren't touched.")
        }
        .alert("Couldn't remove it", isPresented: isPresent($refusal), presenting: refusal) { _ in
            Button("OK") {}
        } message: { Text($0) }
        // Set here so the sheets get it too.
        .tint(.primary)
        .task(id: Request(addresses: model.store.wallets.map(\.address), tokens: model.store.customTokens.map(\.id), settings: model.settings.settings)) {
            await model.portfolio.refresh()
        }
        .task(id: scenePhase) {
            // Keeps an open app current, and catches up one that comes back.
            while scenePhase == .active, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if !Task.isCancelled { await model.portfolio.refreshIfStale() }
            }
        }
    }

    private func remove(_ wallet: Wallet) {
        do {
            try model.store.removeWallet(wallet.id)
            if navigation.screen == .wallet(wallet.id) { navigation.show(.portfolio) }
            navigation.path.removeAll { $0 == .wallet(wallet.id) }
        } catch {
            refusal = error.localizedDescription
        }
    }

    private func isPresent<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
    }
}

/// The iPhone, and an iPad window as narrow as one.
private struct TabsRoot: View {
    @Environment(Navigation.self) private var navigation

    private var tab: Binding<Navigation.Screen> {
        Binding { navigation.screen } set: { navigation.show($0) }
    }

    var body: some View {
        TabView(selection: tab) {
            Tab("Portfolio", systemImage: "chart.pie", value: .portfolio) { Stack(screen: .portfolio) { PortfolioView() } }
            Tab("Wallets", systemImage: "wallet.bifold", value: .wallets) { Stack(screen: .wallets) { WalletsView() } }
            Tab("ETH Price", systemImage: "chart.xyaxis.line", value: .ethPrice) { Stack(screen: .ethPrice) { ETHPriceView() } }
            Tab("Settings", systemImage: "gearshape", value: .settings) { Stack(screen: .settings) { SettingsView() } }
        }
    }
}

/// The Mac, and the iPad.
private struct SidebarRoot: View {
    @Environment(Navigation.self) private var navigation

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            Stack(screen: navigation.screen) {
                switch navigation.screen {
                case .portfolio, .wallets: PortfolioView()
                case let .wallet(id): WalletView(id: id)
                case .ethPrice: ETHPriceView()
                case .settings: SettingsView()
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }
}

/// A screen with what's opened on top of it.
private struct Stack<Content: View>: View {
    let screen: Navigation.Screen
    @ViewBuilder let content: Content
    @Environment(Navigation.self) private var navigation

    /// Only the screen that's showing has anything on top.
    private var path: Binding<[Navigation.Route]> {
        Binding { navigation.screen == screen ? navigation.path : [] } set: { if navigation.screen == screen { navigation.path = $0 } }
    }

    var body: some View {
        NavigationStack(path: path) {
            content.navigationDestination(for: Navigation.Route.self) { route in
                switch route {
                case let .wallet(id): WalletView(id: id)
                case let .asset(id, wallet): AssetView(id: id, wallet: wallet)
                }
            }
        }
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation

    private var selection: Binding<Navigation.Screen?> {
        Binding { navigation.screen } set: { if let screen = $0 { navigation.show(screen) } }
    }

    var body: some View {
        List(selection: selection) {
            row("Portfolio", "chart.pie").tag(Navigation.Screen.portfolio)
            row("ETH Price", "chart.xyaxis.line").tag(Navigation.Screen.ethPrice)
            Section {
                ForEach(model.store.wallets) { wallet in
                    SidebarWallet(wallet: wallet)
                        .tag(Navigation.Screen.wallet(wallet.id))
                        .contextMenu { WalletActions(wallet: wallet) }
                }
                .onMove { try? model.store.moveWallets(from: $0, to: $1) }
                Button { navigation.isAddingWallet = true } label: { row("Add Wallet…", "plus") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Wallets").font(.mono(.caption, weight: .semibold)).textCase(nil)
            }
            #if os(iOS)
            Section {
                row("Settings", "gearshape").tag(Navigation.Screen.settings)
            }
            #endif
        }
        .navigationTitle("ETHmetal")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// The sidebar sets its own font on anything that doesn't have one.
    private func row(_ title: String, _ systemImage: String) -> some View {
        Label { Text(title).font(.mono(.callout)) } icon: { Image(systemName: systemImage) }
    }
}

private struct SidebarWallet: View {
    let wallet: Wallet
    @Environment(AppModel.self) private var model

    var body: some View {
        let summary = model.portfolio.summary(of: wallet)
        VStack(alignment: .leading, spacing: 2) {
            Text(wallet.label).font(.mono(.callout)).lineLimit(1)
            HStack(spacing: 4) {
                Text(summary.total.map(Units.dollars) ?? (summary.isLoading ? "Loading…" : "Unknown"))
                if !summary.gaps.isEmpty {
                    Image(systemName: "exclamationmark.triangle").accessibilityLabel("Incomplete")
                }
            }
            .font(.mono(.caption))
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
