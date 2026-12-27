import EthmetalKit
import SwiftUI

/// What a total leaves out, and why.
struct NoticeList: View {
    let notices: [Notice]

    var body: some View {
        if !notices.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(notices) { notice in
                        if notice != notices.first { Hairline() }
                        NoticeRow(title: notice.title, detail: notice.detail)
                            .padding(16)
                    }
                }
            }
            .accessibilityIdentifier("notices")
        }
    }
}

struct NoticeRow: View {
    let title: String
    let detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Color.failure)
                .accessibilityLabel("Problem")
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.mono(.footnote, weight: .semibold))
                if let detail {
                    Text(detail)
                        .font(.mono(.footnote))
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// An empty screen's message, in the app's font.
struct EmptyState<Actions: View>: View {
    let title: String
    let systemImage: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        ContentUnavailableView {
            Label { Text(title).font(.mono(.title3, weight: .semibold)) } icon: { Image(systemName: systemImage) }
        } description: {
            Text(message).font(.mono(.footnote))
        } actions: {
            actions
        }
    }
}

extension EmptyState where Actions == EmptyView {
    init(title: String, systemImage: String, message: String) {
        self.init(title: title, systemImage: systemImage, message: message) { EmptyView() }
    }
}
