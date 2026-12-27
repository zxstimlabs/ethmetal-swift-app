import Foundation
import Synchronization
import Testing
@testable import EthmetalKit

/// Answers HTTP requests in place of the network, each test with its own answers.
final class StubHTTP: URLProtocol {
    struct Reply: Sendable {
        var status = 200
        var body: JSONValue = .null
        var text: String?
        static let offline = Reply(status: -1)
    }

    struct Request: Sendable {
        let url: URL
        let method: String
        let headers: [String: String]
        let json: JSONValue

        /// The JSON-RPC methods asked for.
        var methods: [String] { (json.array ?? [json]).compactMap { $0["method"]?.string } }
    }

    typealias Handler = @Sendable (Request) -> Reply

    final class Log: Sendable {
        private let all = Mutex<[Request]>([])
        var requests: [Request] { all.withLock { $0 } }
        func hosts() -> [String] { requests.compactMap { $0.url.host() } }
        fileprivate func add(_ request: Request) { all.withLock { $0.append(request) } }
    }

    private static let handlers = Mutex<[String: (Handler, Log)]>([:])
    private static let header = "X-Stub"

    static func session(_ handler: @escaping Handler) -> (URLSession, Log) {
        let id = UUID().uuidString
        let log = Log()
        handlers.withLock { $0[id] = (handler, log) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubHTTP.self]
        configuration.httpAdditionalHeaders = [header: id]
        return (URLSession(configuration: configuration), log)
    }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let id = request.value(forHTTPHeaderField: Self.header), let (handler, log) = Self.handlers.withLock({ $0[id] }), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let stub = Request(url: url, method: request.httpMethod ?? "GET", headers: request.allHTTPHeaderFields ?? [:], json: (try? JSONDecoder().decode(JSONValue.self, from: Self.body(of: request))) ?? .null)
        log.add(stub)
        let reply = handler(stub)
        if reply.status < 0 {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.text.map { Data($0.utf8) } ?? (try? JSONEncoder().encode(reply.body)) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(of request: URLRequest) -> Data {
        guard let stream = request.httpBodyStream else { return request.httpBody ?? Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return data }
            data.append(contentsOf: buffer[..<count])
        }
    }
}

struct RPCClientTests {
    private static func endpoint(_ host: String, batch: Int = 50, history: Bool = true, proofs: Bool = true) -> Endpoint {
        Endpoint("https://\(host)/key-123", batch: batch, history: history, proofs: proofs)
    }

    /// A server on a chain that answers every other call with `answer`.
    private static func serve(_ request: StubHTTP.Request, chain: Int = 1, answer: (JSONValue) -> JSONValue) -> StubHTTP.Reply {
        func reply(_ call: JSONValue) -> JSONValue {
            if call["method"] == "eth_chainId" { return ["jsonrpc": "2.0", "id": call["id"]!, "result": .string("0x" + String(chain, radix: 16))] }
            return .object(["jsonrpc": "2.0", "id": call["id"]!].merging(answer(call).object ?? [:]) { $1 })
        }
        if let calls = request.json.array { return .init(body: .array(calls.map(reply))) }
        return .init(body: reply(request.json))
    }

    private func client(_ hosts: [Endpoint], handler: @escaping StubHTTP.Handler) -> (RPCClient, StubHTTP.Log) {
        let (session, log) = StubHTTP.session(handler)
        return (RPCClient(chain: .ethereum, endpoints: hosts, session: session), log)
    }

    private let calls = (0 ..< 5).map { RPCRequest("eth_test", [.number(Decimal($0))]) }

    @Test func `answers go to their own calls, whatever order they come back in`() async throws {
        let (client, log) = client([Self.endpoint("a.example")]) { request in
            let reply = Self.serve(request) { ["result": $0["params"]!.array![0]] }
            return .init(body: .array(reply.body.array!.reversed()))
        }
        let results = try await client.send(calls, needs: .latest)
        #expect(results == (0 ..< 5).map { .success(.number(Decimal($0))) })
        // The chain check rode along.
        #expect(log.requests.count == 1)
        #expect(log.requests[0].methods.first == "eth_chainId")
        // Once checked, it isn't asked again.
        _ = try await client.send(calls, needs: .latest)
        #expect(log.requests[1].methods.contains("eth_chainId") == false)
    }

    @Test func `the next server takes over for one that's down`() async throws {
        let (client, log) = client([Self.endpoint("down.example"), Self.endpoint("up.example")]) { request in
            request.url.host() == "down.example" ? .offline : Self.serve(request) { _ in ["result": "0x1"] }
        }
        #expect(try await client.send(calls, needs: .latest).allSatisfy { $0 == .success("0x1") })
        #expect(log.hosts() == ["down.example", "up.example"])
        // It rests for a while, so the next calls don't wait for it.
        _ = try await client.send(calls, needs: .latest)
        #expect(log.hosts() == ["down.example", "up.example", "up.example"])
    }

    @Test func `a server on another chain is never believed`() async throws {
        let (client, _) = client([Self.endpoint("wrong.example")]) { request in
            Self.serve(request, chain: 137) { _ in ["result": "0xbad"] }
        }
        let results = try await client.send(calls, needs: .latest)
        #expect(results.allSatisfy { $0 == .failure(.wrongChain(host: "wrong.example", expected: "Ethereum", actual: "137")) })
    }

    @Test func `only the calls that failed go to the next server`() async throws {
        let (client, log) = client([Self.endpoint("a.example"), Self.endpoint("b.example")]) { request in
            Self.serve(request) { call in
                if request.url.host() == "a.example", call["params"]!.array![0] == 3 { return ["error": ["code": -32000, "message": "missing trie node"]] }
                return ["result": .string(request.url.host()!)]
            }
        }
        let results = try await client.send(calls, needs: .latest).map { try $0.get().string }
        #expect(results == ["a.example", "a.example", "a.example", "b.example", "a.example"])
        #expect(log.requests[1].json.array?.count == 2) // The chain check and one call.
    }

    @Test func `a revert is an answer, not a reason to ask around`() async throws {
        let (client, log) = client([Self.endpoint("a.example"), Self.endpoint("b.example")]) { request in
            Self.serve(request) { _ in ["error": ["code": 3, "message": "execution reverted", "data": "0x08c379a0"]] }
        }
        let results = try await client.send([calls[0]], needs: .latest)
        guard case let .failure(failure) = results[0] else { Issue.record("should fail"); return }
        #expect(failure.isRevert)
        #expect(log.hosts() == ["a.example"])
    }

    @Test func `a batch the server won't take is halved`() async throws {
        let (client, log) = client([Self.endpoint("small.example")]) { request in
            if let count = request.json.array?.count, count > 2 { return .init(status: 400, body: ["message": "batch too large"]) }
            return Self.serve(request) { ["result": $0["params"]!.array![0]] }
        }
        let results = try await client.send(calls, needs: .latest)
        #expect(results == (0 ..< 5).map { .success(.number(Decimal($0))) })
        #expect(log.requests.count > 3)
    }

    @Test func `long lists go out in the server's batch size`() async throws {
        let (client, log) = client([Self.endpoint("a.example", batch: 3)]) { request in
            Self.serve(request) { ["result": $0["params"]!.array![0]] }
        }
        let results = try await client.send((0 ..< 10).map { RPCRequest("eth_test", [.number(Decimal($0))]) }, needs: .latest)
        #expect(results == (0 ..< 10).map { .success(.number(Decimal($0))) })
        #expect(log.requests.allSatisfy { ($0.json.array?.count ?? 1) <= 3 })
    }

    @Test func `old state is only asked of servers that have it`() async throws {
        let (client, log) = client([Self.endpoint("new.example", history: false), Self.endpoint("archive.example", proofs: false)]) { request in
            Self.serve(request) { _ in ["result": "0x1"] }
        }
        _ = try await client.send([calls[0]], needs: .history)
        #expect(log.hosts() == ["archive.example"])
        let proofs = try await client.send([calls[0]], needs: .proofs)
        guard case .failure(.noServer) = proofs[0] else { Issue.record("nobody serves proofs"); return }
    }

    @Test func `errors name the host and never the URL, which may hold a key`() async throws {
        let (client, _) = client([Self.endpoint("a.example")]) { _ in .init(status: 401, text: "bad key") }
        let results = try await client.send([calls[0]], needs: .latest)
        guard case let .failure(failure) = results[0] else { Issue.record("should fail"); return }
        #expect(failure.localizedDescription == "a.example answered HTTP 401: bad key")
    }

    @Test func `a missing answer is a failure, not a zero`() async throws {
        let (client, _) = client([Self.endpoint("a.example")]) { request in
            // Never answers call 3, however it's asked.
            let calls = (request.json.array ?? [request.json]).filter { $0["params"] != [3] }
            return .init(body: Self.serve(.init(url: request.url, method: "POST", headers: [:], json: .array(calls))) { _ in ["result": "0x1"] }.body)
        }
        let results = try await client.send(calls, needs: .latest)
        #expect(results.map { (try? $0.get()) != nil } == [true, true, true, false, true])
    }

    @Test func `recognizes how servers say they lack old state`() {
        for message in ["missing trie node 1234 (path )", "historical state 0xabc is not available", "distance to target block exceeds maximum proof window", "state at block #123 is pruned"] {
            #expect(RPCFailure.rpc(host: "a", code: -32000, message: message, data: nil).isMissingState, "\(message)")
        }
        #expect(!RPCFailure.rpc(host: "a", code: 3, message: "execution reverted: archive", data: nil).isMissingState)
        #expect(RPCFailure.rpc(host: "a", code: -32005, message: "daily quota", data: nil).isRateLimit)
        #expect(RPCFailure.http(host: "a", status: 429, message: nil).localizedDescription == "a is refusing requests for now: too many requests.")
    }

    @Test func `custom server URLs are checked`() throws {
        #expect(try Endpoint.parse(" https://eth.example/v2/abc ").get().absoluteString == "https://eth.example/v2/abc")
        #expect(try Endpoint.parse("http://localhost:8545").get().port == 8545)
        #expect(try Endpoint.parse("http://node.local:8545").get().host() == "node.local")
        for text in ["", "eth.example", "http://eth.example", "ftp://eth.example", "https://"] {
            #expect(throws: Endpoint.InvalidURL.self, "\(text)") { try Endpoint.parse(text).get() }
        }
    }
}
