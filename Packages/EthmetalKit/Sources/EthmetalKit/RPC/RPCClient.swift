import Foundation
import Synchronization

/// JSON-RPC over HTTP to one chain, through one custom server or a list of default ones.
///
/// Calls sent together go as one JSON-RPC batch. A call a server can't answer moves on to the next
/// one, except a revert, which is an answer. Every server has to say it's on the right chain before
/// anything it says is used, or another chain's balances could pass for this one's.
public final class RPCClient: RPCCaller {
    public let chain: Chain
    public let endpoints: [Endpoint]
    private let session: URLSession
    private let budget: RequestBudget
    private let health = Mutex(Health())

    private struct Health {
        var verified: Set<URL> = []
        /// Servers that just failed go to the back of the line until this time.
        var resting: [URL: ContinuousClock.Instant] = [:]
    }

    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 40
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    public init(chain: Chain, endpoints: [Endpoint], session: URLSession = makeSession(), budget: RequestBudget = RequestBudget()) {
        self.chain = chain
        self.endpoints = endpoints
        self.session = session
        self.budget = budget
    }

    @concurrent public func send(_ requests: [RPCRequest], needs: RPCNeeds) async throws -> [Result<JSONValue, RPCFailure>] {
        let able = endpoints.filter(needs.areMet)
        guard !able.isEmpty else {
            let failure = RPCFailure.noServer("None of the servers for \(chain.name) can do this.")
            return requests.map { _ in .failure(failure) }
        }
        var results = [Result<JSONValue, RPCFailure>?](repeating: nil, count: requests.count)
        var failures = [RPCFailure?](repeating: nil, count: requests.count)

        for round in 0 ..< 2 {
            for endpoint in inOrder(able) {
                let pending = results.indices.filter { results[$0] == nil && (round == 0 || failures[$0]?.isTransient == true) }
                if pending.isEmpty { break }
                let replies = try await send(pending.map { requests[$0] }, to: endpoint)
                for (index, reply) in zip(pending, replies) {
                    switch reply {
                    case .success: results[index] = reply
                    case let .failure(failure) where failure.isRevert: results[index] = reply
                    case let .failure(failure):
                        if failure.weight > (failures[index]?.weight ?? -1) { failures[index] = failure }
                    }
                }
            }
            guard zip(results, failures).contains(where: { $0 == nil && $1?.isTransient == true }) else { break }
            if round == 0 { try await Task.sleep(for: .milliseconds(600)) }
        }
        return zip(results, failures).map { result, failure in
            result ?? .failure(failure ?? .noServer("No server answered."))
        }
    }

    /// Working servers in order of preference, then the ones that just failed.
    private func inOrder(_ endpoints: [Endpoint]) -> [Endpoint] {
        let now = ContinuousClock.now
        let resting = health.withLock { health in
            health.resting = health.resting.filter { $0.value > now }
            return Set(health.resting.keys)
        }
        return endpoints.filter { !resting.contains($0.url) } + endpoints.filter { resting.contains($0.url) }
    }

    private func rest(_ endpoint: Endpoint) {
        health.withLock { $0.resting[endpoint.url] = .now + .seconds(60) }
    }

    // MARK: - One server

    private func send(_ requests: [RPCRequest], to endpoint: Endpoint) async throws -> [Result<JSONValue, RPCFailure>] {
        var requests = requests[...]
        var results: [Result<JSONValue, RPCFailure>] = []

        if !health.withLock({ $0.verified.contains(endpoint.url) }) {
            // Ask for the chain along with the first calls, so checking costs no extra round trip.
            let first = Array(requests.prefix(max(1, endpoint.batchSize - 1)))
            let replies = try await post([RPCRequest("eth_chainId")] + first, to: endpoint)
            if let failure = chainFailure(replies.first, endpoint: endpoint) {
                rest(endpoint)
                return requests.map { _ in .failure(failure) }
            }
            health.withLock { _ = $0.verified.insert(endpoint.url) }
            results += replies.dropFirst()
            requests = requests.dropFirst(first.count)
        }

        let chunks = stride(from: requests.startIndex, to: requests.endIndex, by: endpoint.batchSize).map {
            Array(requests[$0 ..< min($0 + endpoint.batchSize, requests.endIndex)])
        }
        results += try await withThrowingTaskGroup(of: (Int, [Result<JSONValue, RPCFailure>]).self) { group in
            for (index, chunk) in chunks.enumerated() {
                group.addTask { (index, try await self.post(chunk, to: endpoint)) }
            }
            var replies = [[Result<JSONValue, RPCFailure>]](repeating: [], count: chunks.count)
            for try await (index, reply) in group { replies[index] = reply }
            return replies.flatMap(\.self)
        }

        let failed = results.contains { if case let .failure(failure) = $0 { failure.isTransient } else { false } }
        if failed { rest(endpoint) }
        return results
    }

    private func chainFailure(_ reply: Result<JSONValue, RPCFailure>?, endpoint: Endpoint) -> RPCFailure? {
        switch reply {
        case let .failure(failure): return failure
        case let .success(value):
            guard let actual = value.string.flatMap({ Int($0.dropFirst(2), radix: 16) }) else {
                return .malformed(host: endpoint.host, reason: "its chain ID isn't a number")
            }
            return actual == chain.number ? nil : .wrongChain(host: endpoint.host, expected: chain.name, actual: String(actual))
        case nil: return .malformed(host: endpoint.host, reason: "no answer")
        }
    }

    private struct Call: Encodable {
        let jsonrpc = "2.0"
        let id: Int
        let method: String
        let params: [JSONValue]
    }

    /// One HTTP request. A batch the server won't take is halved until it does.
    private func post(_ requests: [RPCRequest], to endpoint: Endpoint) async throws -> [Result<JSONValue, RPCFailure>] {
        guard !requests.isEmpty else { return [] }
        try await budget.acquire()

        var request = URLRequest(url: endpoint.url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let calls = requests.enumerated().map { Call(id: $0 + 1, method: $1.method, params: $1.params) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        request.httpBody = try calls.count == 1 ? encoder.encode(calls[0]) : encoder.encode(calls)

        let body: Data
        let response: URLResponse
        do {
            (body, response) = try await session.data(for: request)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            let failure = RPCFailure.unreachable(host: endpoint.host, reason: error.localizedDescription)
            return requests.map { _ in .failure(failure) }
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        let json = try? JSONDecoder().decode(JSONValue.self, from: body)
        if let results = Self.results(in: json, count: requests.count, host: endpoint.host) { return results }

        let failure = Self.failure(in: json, body: body, status: status, host: endpoint.host)
        if requests.count > 1, !failure.isTransient {
            let middle = requests.count / 2
            let first = try await post(Array(requests[..<middle]), to: endpoint)
            return first + (try await post(Array(requests[middle...]), to: endpoint))
        }
        return requests.map { _ in .failure(failure) }
    }

    /// The answers, matched to the calls by ID, or nil when they aren't all there.
    private static func results(in json: JSONValue?, count: Int, host: String) -> [Result<JSONValue, RPCFailure>]? {
        let replies: [JSONValue]
        switch json {
        case let .array(items): replies = items
        case .object where count == 1: replies = [json!]
        default: return nil
        }
        var results = [Result<JSONValue, RPCFailure>?](repeating: nil, count: count)
        for reply in replies {
            // A single answer is this call's, whatever ID an error came back with.
            guard let id = count == 1 ? 1 : reply["id"]?.int, (1 ... count).contains(id) else { continue }
            if let error = reply["error"]?.object {
                results[id - 1] = .failure(rpcFailure(error, host: host))
            } else if let result = reply.object?["result"] {
                results[id - 1] = .success(result)
            }
        }
        let found = results.compactMap(\.self)
        return found.count == count ? found : nil
    }

    private static func rpcFailure(_ error: [String: JSONValue], host: String) -> RPCFailure {
        // The revert data is a hex string, or sits one level down.
        let data = error["data"]?.string ?? error["data"]?["data"]?.string
        return .rpc(
            host: host,
            code: error["code"]?.int ?? 0,
            message: clipped(error["message"]?.string ?? "unknown error"),
            data: data.flatMap { $0.hasPrefix("0x") ? Data(hexString: $0) : nil }
        )
    }

    private static func failure(in json: JSONValue?, body: Data, status: Int, host: String) -> RPCFailure {
        if let error = json?["error"]?.object ?? json?.array?.first?["error"]?.object { return rpcFailure(error, host: host) }
        guard (200 ..< 300).contains(status) else {
            return .http(host: host, status: status, message: readable(json, body))
        }
        return .malformed(host: host, reason: "it isn't JSON-RPC")
    }

    /// What the server said, if it's a line of text and not a web page.
    private static func readable(_ json: JSONValue?, _ body: Data) -> String? {
        if let message = json?["error"]?.string ?? json?["message"]?.string { return clipped(message) }
        let text = String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.hasPrefix("<") || text.hasPrefix("{") ? nil : clipped(text)
    }

    private static func clipped(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.count > 200 ? line.prefix(200) + "…" : line
    }
}
