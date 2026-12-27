import EthmetalKit
import SwiftUI

/// A whole address, never cut short: one line, a bit smaller if it has to be, or several at the largest
/// text sizes.
struct AddressText: View {
    let address: Address
    var style: Font.TextStyle = .footnote

    var body: some View {
        Text(address.checksummed)
            .font(.mono(style))
            .wholeAddress()
            .textSelection(.enabled)
            .accessibilityLabel("Address \(address.checksummed)")
    }
}

extension View {
    /// Keeps an address in one line, or in as many as it takes at the largest text sizes.
    func wholeAddress() -> some View { modifier(WholeAddress()) }
}

private struct WholeAddress: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.5)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Copies text and says so for a moment.
struct CopyButton: View {
    let text: String
    var label = "Copy address"
    @State private var isCopied = false

    var body: some View {
        Button {
            Clipboard.copy(text)
            isCopied = true
        } label: {
            Label(isCopied ? "Copied" : label, systemImage: isCopied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            isCopied = false
        }
        #if os(iOS)
        .sensoryFeedback(.success, trigger: isCopied) { _, new in new }
        #endif
    }
}

enum Clipboard {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
