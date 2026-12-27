import Charts
import EthmetalKit
import SwiftUI

/// ETH's price over time. Touch or hover for a point; its price can then be looked up in full.
struct ChartCard: View {
    let zone: Zone
    let inspect: (PricePoint) -> Void
    @Environment(AppModel.self) private var model
    @State private var selected: Date?
    /// Stays after the finger lifts, so it can be looked up.
    @State private var pinned: PricePoint?

    var body: some View {
        @Bindable var price = model.ethPrice
        Card("Chart") {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Range", selection: $price.range) {
                    ForEach(ETHPriceModel.Range.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                switch price.chart {
                case .idle, .loading:
                    ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                case let .failed(message, hint):
                    VStack(alignment: .leading, spacing: 12) {
                        NoticeRow(title: message, detail: hint)
                        Button("Try again") { Task { await price.loadChart(force: true) } }.buttonStyle(.chip)
                    }
                case let .loaded(series) where series.points.isEmpty:
                    NoticeRow(title: "No prices in this range", detail: nil)
                case let .loaded(series):
                    loaded(series)
                }
            }
            .padding(16)
        }
        .task(id: price.range) {
            pinned = nil
            await price.loadChart()
        }
    }

    @ViewBuilder
    private func loaded(_ series: PriceSeries) -> some View {
        let point = pinned ?? series.points[series.points.count - 1]
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Units.price(point.price)).font(.mono(.title2, weight: .bold))
                if pinned == nil, let first = series.points.first, first.price.approximate > 0 {
                    Text(Percent.change(point.price.approximate / first.price.approximate - 1))
                        .font(.mono(.footnote))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if pinned != nil { Button("Look up") { inspect(point) }.buttonStyle(.chip) }
            }
            Text("\(zone.text(point.timestamp)) · block \(Units.grouped(point.block))")
                .font(.mono(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        plot(series)
        table(series)
        Text(footer(series))
            .font(.mono(.caption))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func plot(_ series: PriceSeries) -> some View {
        Chart {
            ForEach(series.points) { point in
                LineMark(x: .value("Time", point.date), y: .value("USDC", point.price.approximate))
                    .lineStyle(StrokeStyle(lineWidth: 1.75, lineJoin: .round))
            }
            if let pinned {
                RuleMark(x: .value("Time", pinned.date))
                    .foregroundStyle(Theme.hairline)
                PointMark(x: .value("Time", pinned.date), y: .value("USDC", pinned.price.approximate))
                    .symbolSize(50)
            }
        }
        .foregroundStyle(Color.primary)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXSelection(value: $selected)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Theme.hairline)
                AxisValueLabel {
                    if let date = value.as(Date.self) { Text(axisLabel(date)).font(.mono(.caption2)) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { value in
                AxisGridLine().foregroundStyle(Theme.hairline)
                AxisValueLabel {
                    if let amount = value.as(Double.self) { Text("$" + Units.grouped(Int(amount.rounded()))).font(.mono(.caption2)) }
                }
            }
        }
        .frame(height: 300)
        .onChange(of: selected) { _, date in
            guard let date else { return }
            pinned = series.points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }
        .accessibilityLabel("ETH price chart, \(model.ethPrice.range.rawValue)")
    }

    private func table(_ series: PriceSeries) -> some View {
        DisclosureGroup {
            VStack(spacing: 6) {
                ForEach(series.points.reversed()) { point in
                    Button { inspect(point) } label: {
                        HStack {
                            Text(zone.text(point.timestamp)).foregroundStyle(.secondary)
                            Spacer()
                            Text(Units.price(point.price))
                        }
                        .font(.mono(.caption))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 8)
        } label: {
            Text("All \(series.points.count) points").font(.mono(.footnote, weight: .medium))
        }
        .tint(.primary)
    }

    private func axisLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone.timeZone
        formatter.dateFormat = switch model.ethPrice.range {
        case .day: "HH:mm"
        case .week, .month: "d MMM"
        case .year: "MMM yy"
        case .all: "yyyy"
        }
        return formatter.string(from: date)
    }

    private func footer(_ series: PriceSeries) -> String {
        let names = ["v3": "Uniswap v3", "v2": "Uniswap v2", "v1": "Uniswap v1"]
        let pools = Set(series.points.map(\.pool.rawValue)).sorted(by: >).compactMap { names[$0] }
        var text = "\(series.points.count) prices from \(pools.joined(separator: ", "))."
        if series.missing > 0 { text += " \(series.missing) more are missing: the server doesn't keep state that old." }
        return text
    }
}
