import Foundation
import Observation

/// The ETH price screen: a lookup at one moment, its proof, and the chart.
@MainActor
@Observable
public final class ETHPriceModel {
    public enum Phase<Value: Hashable & Sendable>: Hashable, Sendable {
        case idle
        case loading
        case loaded(Value)
        case failed(String, hint: String?)

        public var value: Value? { if case let .loaded(value) = self { value } else { nil } }
        public var isLoading: Bool { self == .loading }
    }

    public enum Range: String, CaseIterable, Identifiable, Sendable {
        case day = "1D", week = "1W", month = "1M", year = "1Y", all = "All"

        public var id: Self { self }

        var seconds: Int? {
            switch self {
            case .day: 86_400
            case .week: 7 * 86_400
            case .month: 30 * 86_400
            case .year: 365 * 86_400
            case .all: nil
            }
        }
    }

    public private(set) var lookup: Phase<ETHPriceResult> = .idle
    public private(set) var progress: PriceProgress?
    /// The time last looked up, in Unix seconds.
    public private(set) var target: Int?
    public private(set) var proof: Phase<PriceProof> = .idle
    public private(set) var charts: [Range: Phase<PriceSeries>] = [:]
    public var range: Range = .month

    @ObservationIgnored private let connections: Connections
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var lookupTask: Task<Void, Never>?
    @ObservationIgnored private var proofTask: Task<Void, Never>?
    @ObservationIgnored private var chartTimes: [Range: Date] = [:]
    @ObservationIgnored private var chartTasks: [Range: Task<Void, Never>] = [:]

    public init(connections: Connections, now: @escaping () -> Date = { .now }) {
        self.connections = connections
        self.now = now
    }

    public var chart: Phase<PriceSeries> { charts[range] ?? .idle }

    /// Why a time can't be looked up, or nil if it can.
    public func problem(with time: Int) -> String? {
        if time > Int(now().timeIntervalSince1970) { return "That's in the future." }
        if time < ETHPriceLimits.earliest { return "There's no price before 21 January 2019, 03:26:38 UTC, when the first ETH/USDC pool got its first deposit." }
        return nil
    }

    @discardableResult
    public func lookUp(_ time: Int) -> Task<Void, Never> {
        lookupTask?.cancel()
        proofTask?.cancel()
        proof = .idle
        target = time
        lookup = .loading
        progress = nil
        let engine = connections.ethPrice
        let report: @Sendable (PriceProgress) -> Void = { [weak self] progress in
            Task { @MainActor in self?.note(progress, for: time) }
        }
        let task = Task {
            do {
                let result = try await engine.price(at: time, onProgress: report)
                try Task.checkCancellation()
                lookup = .loaded(result)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                lookup = Self.failure(error)
            }
        }
        lookupTask = task
        return task
    }

    private func note(_ progress: PriceProgress, for time: Int) {
        if target == time, lookup.isLoading { self.progress = progress }
    }

    @discardableResult
    public func prove() -> Task<Void, Never>? {
        guard case let .loaded(result) = lookup, !proof.isLoading else { return nil }
        proof = .loading
        let engine = connections.ethPrice
        let task = Task {
            do {
                let value = try await engine.prove(result)
                try Task.checkCancellation()
                proof = .loaded(value)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                proof = Self.failure(error)
            }
        }
        proofTask = task
        return task
    }

    /// Loads the current range's chart, unless it was loaded in the last five minutes. The model owns
    /// the work, so a view that goes away can't leave another one waiting for it.
    public func loadChart(force: Bool = false) async {
        let range = range
        if let running = chartTasks[range] { return await running.value }
        if !force, charts[range]?.value != nil, let time = chartTimes[range], now().timeIntervalSince(time) < 300 { return }
        if charts[range]?.value == nil { charts[range] = .loading }
        let engine = connections.ethPrice
        let start = range.seconds.map { Int(now().timeIntervalSince1970) - $0 } ?? ETHPriceLimits.earliest
        let task = Task {
            do {
                charts[range] = .loaded(try await engine.series(from: start))
                chartTimes[range] = now()
            } catch {
                charts[range] = Self.failure(error)
            }
            chartTasks[range] = nil
        }
        chartTasks[range] = task
        await task.value
    }

    private static func failure<Value>(_ error: any Error) -> Phase<Value> {
        .failed(error.localizedDescription, hint: (error as? ETHPriceError)?.hint)
    }
}
