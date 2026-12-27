import EthmetalKit
import SwiftUI

/// Adds a token the bundled list doesn't have, by its contract's address.
struct TokenEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var chain = Chain.ethereum
    @State private var text = ""
    @State private var found: Asset?
    @State private var problem: String?
    @State private var isLooking = false

    private struct Query: Hashable {
        let chain: Chain
        let text: String
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Chain", selection: $chain) {
                        ForEach(model.settings.chains) { Text($0.name).tag($0) }
                    }
                    TextField("Contract address", text: $text, prompt: Text("0x…"), axis: .vertical)
                        .labelsHidden()
                        .lineLimit(1 ... 3)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                } header: {
                    FormHeader("Token contract")
                } footer: {
                    FormFooter("Anyone can make a token with any name. Take the address from the project itself, not from a transfer you didn't expect.")
                }
                if isLooking {
                    Section { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Asking the contract").foregroundStyle(.secondary) } }
                }
                if let found {
                    Section {
                        LabeledContent("Symbol", value: found.symbol)
                        LabeledContent("Name", value: found.name)
                        LabeledContent("Decimals", value: "\(found.decimals)")
                    }
                }
                if let problem {
                    Section { NoticeRow(title: "Can't add this", detail: problem) }
                }
            }
            .formStyle(.grouped)
            .font(.mono(.callout))
            .navigationTitle("Add token")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add", action: add).disabled(found == nil) }
            }
            .task(id: Query(chain: chain, text: text)) { await look() }
            .onAppear { if let first = model.settings.chains.first { chain = first } }
        }
        .font(.mono())
        #if os(macOS)
        .frame(width: 520, height: 440)
        #endif
    }

    private func look() async {
        found = nil
        problem = nil
        isLooking = false
        let entry = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.isEmpty else { return }
        do {
            let address = try Address(parsing: entry)
            isLooking = true
            let token = try await TokenLookup(rpc: model.connections.rpc(for: chain), chain: chain).token(at: address)
            guard !Task.isCancelled else { return }
            found = token
        } catch let error as Address.ParseError {
            if error == .badChecksum { problem = "This address has a typo: its capital letters don't match its checksum." }
            else if entry.count >= 42 { problem = "That isn't a contract address." }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            problem = error.localizedDescription
        }
        isLooking = false
    }

    private func add() {
        guard let found else { return }
        do {
            try model.store.addToken(found)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
