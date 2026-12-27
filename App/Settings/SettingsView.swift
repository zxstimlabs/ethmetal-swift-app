import EthmetalKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var isAddingToken = false
    @State private var refusal: String?

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            if let problem = settings.problem ?? refusal {
                Section { NoticeRow(title: "Problem with settings", detail: problem) }
            }
            Section {
                ForEach(Chain.all) { chain in
                    Toggle(chain.name, isOn: Binding { settings.chains.contains(chain) } set: { settings.setChain(chain, isOn: $0) })
                        .disabled(settings.chains == [chain])
                }
            } header: { FormHeader("Chains") } footer: { FormFooter("Balances are read on these. ETH's price always comes from Ethereum.") }

            Section {
                // By name: with the IDs of the rows above, the Mac's form mixes the two sections up.
                ForEach(Chain.all, id: \.name) { ServerRow(chain: $0) }
                Toggle("Use public servers as a fallback", isOn: $settings.settings.usesPublicServers)
            } header: { FormHeader("Servers") } footer: {
                FormFooter("Balances are read through rpc.zxstim.com. When it can't answer, public servers step in. Whoever runs the server that answers can see the addresses you follow, together, and your IP address. Your own server for a chain replaces them all.")
            }

            Section {
                Toggle("Token prices from DefiLlama", isOn: $settings.settings.usesTokenPrices)
            } header: { FormHeader("Prices") } footer: {
                FormFooter("DefiLlama is asked for the prices of tokens you hold, so it sees which tokens those are, but not your addresses or amounts. ETH's price needs no one: it's worked out from Uniswap's pools on Ethereum.")
            }

            Section {
                ForEach(model.store.customTokens) { token in
                    TokenRow(token: token) {
                        do { try model.store.removeToken(token.id) } catch { refusal = error.localizedDescription }
                    }
                }
                Button("Add a token…") { isAddingToken = true }
                    .foregroundStyle(.primary)
            } header: { FormHeader("Added tokens") } footer: {
                FormFooter("Checked besides the app's own list of \(TokenList.bundled.tokens.count) large tokens, as of \(TokenList.bundled.date).")
            }

            Section {
                LabeledContent("Version", value: version)
                DisclosureGroup("Open source licenses") {
                    Text(verbatim: Self.licenses)
                        .font(.mono(.footnote))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: { FormHeader("About") } footer: {
                FormFooter("ETHmetal only looks. It has no private keys, can't sign or send anything, collects nothing, and keeps your wallets on this device.")
            }
        }
        .formStyle(.grouped)
        .font(.mono(.callout))
        .tint(Theme.toggle)
        .navigationTitle("Settings")
        .sheet(isPresented: $isAddingToken) { TokenEditor().tint(.primary) }
    }

    private static let licenses: String = {
        guard let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
              let notices = try? String(contentsOf: url, encoding: .utf8) else {
            return "Could not load the license notices."
        }
        return notices
    }()

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?"))"
    }
}

/// A chain's server: the default ones, or the user's own.
private struct ServerRow: View {
    let chain: Chain
    @Environment(AppModel.self) private var model
    @State private var isEditing = false
    @State private var text = ""
    @State private var problem: String?

    private var custom: URL? { model.settings.settings.customServers[chain.id] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TwoSides(spacing: 8) {
                Text(chain.name)
            } trailing: {
                HStack {
                    // The host only: the rest of a server's URL often holds a key.
                    Text(custom?.host() ?? "Default").foregroundStyle(.secondary).lineLimit(1)
                    Button(isEditing ? "Cancel" : "Change") {
                        text = ""
                        problem = nil
                        isEditing.toggle()
                    }
                    .buttonStyle(.chip)
                    .accessibilityLabel(isEditing ? "Cancel" : "Change \(chain.name)'s server")
                }
            }
            if isEditing {
                TextField("Server URL", text: $text, prompt: Text("https://…"))
                    .labelsHidden()
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .onSubmit(save)
                if let problem {
                    Text(problem).font(.mono(.caption)).foregroundStyle(Color.failure)
                }
                HStack {
                    Button("Use this server", action: save).buttonStyle(.chip).disabled(text.isEmpty)
                    if custom != nil {
                        Button("Back to default") {
                            model.settings.settings.customServers[chain.id] = nil
                            isEditing = false
                        }
                        .buttonStyle(.chip)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func save() {
        switch Endpoint.parse(text) {
        case let .success(url):
            model.settings.settings.customServers[chain.id] = url
            isEditing = false
        case let .failure(invalid):
            problem = invalid.message
        }
    }
}

private struct TokenRow: View {
    let token: Asset
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(token.symbol).fontWeight(.semibold)
                Tag(Chain.with(token.id.chain)?.name ?? token.id.chain.rawValue)
                Spacer()
                Button("Remove", action: remove).buttonStyle(.chip)
            }
            if let address = token.id.token { AddressText(address: address, style: .caption) }
        }
    }
}
