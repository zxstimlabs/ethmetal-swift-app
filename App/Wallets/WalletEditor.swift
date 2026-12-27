import EthmetalKit
import SwiftUI

/// Adds a wallet, or changes one.
struct WalletEditor: View {
    let wallet: Wallet?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var entry: AddressEntry
    @State private var label: String
    @State private var refusal: String?
    @FocusState private var focus: Field?

    private enum Field { case address, label }

    init(wallet: Wallet?, connections: Connections) {
        self.wallet = wallet
        _entry = State(initialValue: AddressEntry(wallet: wallet, connections: connections))
        _label = State(initialValue: wallet?.label ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    addressField
                    status
                } header: {
                    FormHeader("Address or ENS name")
                }
                // Above the label, or a small screen's keyboard covers it.
                if let refusal {
                    Section { NoticeRow(title: wallet == nil ? "Not added" : "Not changed", detail: refusal) }
                }
                Section {
                    TextField("Label", text: $label, prompt: Text(suggestedLabel))
                        .labelsHidden()
                        .focused($focus, equals: .label)
                        .onSubmit(save)
                        .accessibilityIdentifier("label")
                } header: {
                    FormHeader("Label")
                } footer: {
                    FormFooter("Only the address is needed. Never type a private key or secret phrase here: ETHmetal has no use for one.")
                }
            }
            .formStyle(.grouped)
            .font(.mono(.callout))
            .navigationTitle(wallet == nil ? "Add wallet" : "Edit wallet")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(wallet == nil ? "Add" : "Save", action: save)
                        .disabled(address == nil)
                        .accessibilityIdentifier("save")
                }
            }
        }
        #if os(macOS)
        .frame(width: 520, height: 330)
        #endif
        .onAppear { if wallet == nil { focus = .address } }
    }

    private var addressField: some View {
        HStack {
            TextField("Address or ENS name", text: text, prompt: Text("0x… or name.eth"), axis: .vertical)
                .labelsHidden()
                .lineLimit(1 ... 3)
                .focused($focus, equals: .address)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .accessibilityIdentifier("address")
            PasteButton(payloadType: String.self) { strings in
                guard let first = strings.first else { return }
                Task { @MainActor in entry.text = first.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .tint(.secondary)
        }
    }

    /// Return in a field that wraps types a new line, so take it as "next".
    private var text: Binding<String> {
        Binding { entry.text } set: { new in
            entry.text = new.filter { !$0.isNewline }
            if new.contains(where: \.isNewline) { focus = .label }
        }
    }

    @ViewBuilder private var status: some View {
        switch entry.state {
        case .empty, .incomplete(nil):
            EmptyView()
        case let .incomplete(message?), let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.mono(.footnote))
                .foregroundStyle(Color.failure)
        case let .lookingUp(name):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking up \(name)").foregroundStyle(.secondary)
            }
            .font(.mono(.footnote))
        case let .ready(address, name):
            if let name {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(name) is").foregroundStyle(.secondary)
                    AddressText(address: address)
                }
                .font(.mono(.footnote))
                .accessibilityIdentifier("resolved")
            }
        }
    }

    private var address: (Address, String?)? {
        if case let .ready(address, name) = entry.state { (address, name) } else { nil }
    }

    /// The name if there is one, or the next number.
    private var suggestedLabel: String {
        address?.1 ?? "Wallet \(model.store.wallets.count + 1)"
    }

    private func save() {
        guard let (address, name) = address else { return }
        let typed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = typed.isEmpty ? suggestedLabel : typed
        do {
            if var changed = wallet {
                changed.label = label
                changed.address = address
                changed.ensName = name
                try model.store.update(changed)
            } else {
                try model.store.add(Wallet(label: label, address: address, ensName: name))
            }
            dismiss()
        } catch {
            refusal = error.localizedDescription
        }
    }
}
