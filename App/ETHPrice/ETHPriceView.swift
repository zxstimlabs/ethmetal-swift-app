import EthmetalKit
import SwiftUI

/// ETH's price at any moment since January 2019, read from Ethereum itself, and a chart. The web app's
/// screen.
struct ETHPriceView: View {
    @Environment(AppModel.self) private var model
    @State private var width: CGFloat = 0
    @AppStorage("priceTimeZone") private var zone = Zone.utc
    @State private var time = Date.now

    var body: some View {
        let isWide = width >= 900
        let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) : AnyLayout(VStackLayout(spacing: 16))
        ScrollView {
            layout {
                VStack(spacing: 16) {
                    LookupCard(time: $time, zone: $zone)
                    ResultCard(zone: zone)
                }
                ChartCard(zone: zone) { point in
                    time = point.date
                    model.ethPrice.lookUp(point.timestamp)
                }
            }
            .padding(isWide ? 24 : 16)
            .frame(maxWidth: 1240)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .navigationTitle("ETH Price")
        .task { if model.ethPrice.lookup == .idle { model.ethPrice.lookUp(Int(Date.now.timeIntervalSince1970)) } }
    }
}

/// How times are shown and entered.
enum Zone: String, CaseIterable, Identifiable {
    case utc = "UTC", local = "Local"

    var id: Self { self }
    var timeZone: TimeZone { self == .utc ? Moment.utc : .current }

    func text(_ timestamp: Int) -> String {
        let text = Moment.text(Date(timeIntervalSince1970: TimeInterval(timestamp)), seconds: true, in: timeZone)
        return self == .utc ? text + " UTC" : text
    }
}

private struct LookupCard: View {
    @Binding var time: Date
    @Binding var zone: Zone
    @Environment(AppModel.self) private var model

    private struct Preset: Identifiable {
        let name: String
        /// Nil for now.
        let time: Int?
        var id: String { name }

        static let all = [
            Preset(name: "Now", time: nil),
            Preset(name: "The Merge", time: 1_663_224_179),
            Preset(name: "Nov 2021 high", time: 1_636_552_800),
            Preset(name: "DeFi summer", time: 1_596_240_000),
            Preset(name: "Black Thursday", time: 1_584_014_400),
            Preset(name: "Earliest", time: ETHPriceLimits.earliest),
        ]
    }

    private var timestamp: Int { Int(time.timeIntervalSince1970) }

    var body: some View {
        Card("Price at a moment") {
            VStack(alignment: .leading, spacing: 14) {
                FlowLayout(spacing: 8) {
                    ForEach(Preset.all) { preset in
                        Button(preset.name) {
                            time = preset.time.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? .now
                            model.ethPrice.lookUp(timestamp)
                        }
                        .buttonStyle(.chip)
                    }
                }
                FlowLayout(spacing: 8) {
                    DatePicker("Date and time", selection: $time, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .environment(\.timeZone, zone.timeZone)
                        .environment(\.locale, Locale(identifier: "en_GB"))
                    // The date picker stops at minutes.
                    Picker("Seconds", selection: seconds) {
                        ForEach(0 ..< 60, id: \.self) { Text(String(format: ":%02d", $0)).tag($0) }
                    }
                    .labelsHidden()
                    .tint(.primary)
                    .fixedSize()
                }
                if let problem = model.ethPrice.problem(with: timestamp) {
                    Text(problem)
                        .font(.mono(.caption))
                        .foregroundStyle(Color.failure)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Get price") { model.ethPrice.lookUp(timestamp) }
                    .buttonStyle(.primary)
                    .disabled(model.ethPrice.problem(with: timestamp) != nil || model.ethPrice.lookup.isLoading)
            }
            .padding(16)
        } accessory: {
            Picker("Time zone", selection: $zone) {
                ForEach(Zone.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }

    private var seconds: Binding<Int> {
        Binding { ((timestamp % 60) + 60) % 60 } set: { new in
            time = Date(timeIntervalSince1970: TimeInterval(timestamp - ((timestamp % 60) + 60) % 60 + new))
        }
    }
}

/// Puts views in rows, starting a new one when the next doesn't fit.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let frames = frames(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        var origin = CGPoint.zero
        var rowHeight: CGFloat = 0
        return subviews.map { subview in
            let size = subview.sizeThatFits(.unspecified)
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + rowHeight + spacing)
                rowHeight = 0
            }
            defer {
                origin.x += size.width + spacing
                rowHeight = max(rowHeight, size.height)
            }
            return CGRect(origin: origin, size: size)
        }
    }
}
