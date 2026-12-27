import Foundation

/// Paces HTTP requests so a burst, such as a chart, stays under what public servers allow. It counts
/// what their limiters count: HTTP requests, so a JSON-RPC batch is one. Requests over budget wait.
public actor RequestBudget {
    public let perSecond: Int
    public let perMinute: Int
    private var sent: [ContinuousClock.Instant] = []
    private let clock = ContinuousClock()

    public init(perSecond: Int = 10, perMinute: Int = 180) {
        self.perSecond = perSecond
        self.perMinute = perMinute
    }

    public func acquire() async throws {
        while let wait = nextWait(at: clock.now) {
            try await Task.sleep(for: max(wait, .milliseconds(5)))
        }
        sent.append(clock.now)
    }

    /// How long until one more request fits both windows, or nil if it fits now.
    private func nextWait(at now: ContinuousClock.Instant) -> Duration? {
        sent.removeAll { $0.duration(to: now) >= .seconds(60) }
        if sent.count >= perMinute {
            return .seconds(60) - sent[sent.count - perMinute].duration(to: now)
        }
        if sent.count >= perSecond {
            let elapsed = sent[sent.count - perSecond].duration(to: now)
            if elapsed < .seconds(1) { return .seconds(1) - elapsed }
        }
        return nil
    }
}
