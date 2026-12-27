import BigInt
import Foundation

public struct RPCRequest: Hashable, Sendable {
    public let method: String
    public let params: [JSONValue]

    public init(_ method: String, _ params: [JSONValue] = []) {
        self.method = method
        self.params = params
    }
}

/// What a request asks of a server beyond the current state.
public struct RPCNeeds: Hashable, Sendable {
    public var history = false
    public var proofs = false

    public static let latest = RPCNeeds()
    public static let history = RPCNeeds(history: true)
    public static let proofs = RPCNeeds(history: true, proofs: true)

    func areMet(by endpoint: Endpoint) -> Bool {
        (!history || endpoint.servesHistory) && (!proofs || endpoint.servesProofs)
    }
}

/// Sends JSON-RPC calls. Everything above this protocol is tested without a network.
public protocol RPCCaller: Sendable {
    /// One result per request, in order. Throws only `CancellationError`.
    func send(_ requests: [RPCRequest], needs: RPCNeeds) async throws -> [Result<JSONValue, RPCFailure>]
}

extension RPCCaller {
    func send(_ request: RPCRequest, needs: RPCNeeds = .latest) async throws -> JSONValue {
        guard let result = try await send([request], needs: needs).first else {
            throw RPCFailure.malformed(host: "The server", reason: "no answer")
        }
        return try result.get()
    }
}

/// Why one JSON-RPC call failed, in words worth showing. Only the server's host is ever named.
public enum RPCFailure: Error, Hashable, Sendable {
    case unreachable(host: String, reason: String)
    case http(host: String, status: Int, message: String?)
    case rpc(host: String, code: Int, message: String, data: Data?)
    case malformed(host: String, reason: String)
    case wrongChain(host: String, expected: String, actual: String)
    case noServer(String)
}

extension RPCFailure: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case _ where isRateLimit:
            "\(host) is refusing requests for now: too many requests."
        case let .unreachable(host, reason):
            "Couldn't reach \(host): \(reason)"
        case let .http(host, status, message):
            "\(host) answered HTTP \(status)" + (message.map { ": \($0)" } ?? ".")
        case let .rpc(host, _, message, _):
            "\(host) says: \(message)"
        case let .malformed(host, reason):
            "\(host) sent an answer that makes no sense: \(reason)."
        case let .wrongChain(host, expected, actual):
            "\(host) isn't serving \(expected): it answered as chain \(actual)."
        case let .noServer(message):
            message
        }
    }

    public var host: String {
        switch self {
        case let .unreachable(host, _), let .http(host, _, _), let .rpc(host, _, _, _), let .malformed(host, _), let .wrongChain(host, _, _): host
        case .noServer: "The server"
        }
    }

    private var text: String {
        switch self {
        case let .http(_, _, message): message ?? ""
        case let .rpc(_, _, message, _): message
        default: ""
        }
    }

    /// The contract refused the call. Every honest server would say the same.
    public var isRevert: Bool {
        guard case let .rpc(_, code, message, _) = self else { return false }
        return code == 3 || message.localizedCaseInsensitiveContains("revert")
    }

    /// The reason a contract gave with `revert("…")`.
    public var revertReason: String? {
        guard case let .rpc(_, _, message, data) = self, isRevert else { return nil }
        if let data, data.prefix(4) == Data([0x08, 0xC3, 0x79, 0xA0]),
           let reason = try? ABI.decode([.string], from: Data(data.dropFirst(4))).first?.string {
            return reason
        }
        guard let marker = message.range(of: "reverted: ") else { return nil }
        return String(message[marker.upperBound...])
    }

    var revertData: Data? {
        if case let .rpc(_, _, _, data) = self { data } else { nil }
    }

    public var isRateLimit: Bool {
        switch self {
        case let .http(_, status, _): status == 429
        case let .rpc(_, code, message, _):
            code == 429 || code == -32005 || message.contains(/rate.?limit|too many requests|quota/.ignoresCase())
        default: false
        }
    }

    /// Asking again a moment later may work.
    var isTransient: Bool {
        switch self {
        case .unreachable: true
        case let .http(_, status, _): status == 429 || status >= 500
        case let .rpc(_, code, _, _): isRateLimit || code == -32603 || code == -32002
        default: false
        }
    }

    /// The server doesn't have the state at that block: it isn't an archive node, or has dropped it.
    /// Wordings differ, so these cover geth, reth, erigon, nethermind, besu and the hosted providers.
    public var isMissingState: Bool {
        !isRevert && text.contains(/missing trie node|historical state|state .*(not available|unavailable|pruned)|header not found|archive|pruned|state histories|distance to target block exceeds|block .*not found|unknown (block|state)/.ignoresCase())
    }

    /// The server refused `eth_getLogs` because it covers too many blocks or finds too much.
    var isLogRange: Bool {
        !isRateLimit && text.contains(/block range|range (is )?too (large|big|wide)|too many (blocks|results|logs)|query returned more than|exceed(s|ed)? (the )?(max|maximum|limit)|response size|limited to|up to a \d+ block|at most \d+ blocks|ranges? over/.ignoresCase())
    }

    /// Old block headers and receipts are dropped by some servers (EIP-4444).
    var isPrunedHistory: Bool {
        text.contains(/pruned|history.*(expired|unavailable)|4444/.ignoresCase())
    }

    /// How much a failure explains, for choosing which of several servers' to show.
    var weight: Int {
        if isMissingState || isLogRange { return 4 }
        switch self {
        case .rpc: return 3
        case .wrongChain: return 3
        case .http: return 2
        case .malformed: return 1
        case .unreachable, .noServer: return 0
        }
    }
}
