import BigInt
import ENSNormalize
import Foundation

/// Looks up the address an ENS name points to, through ENS's Universal Resolver on mainnet. Names
/// kept off-chain, such as cb.id or base.eth ones, are followed to their gateway (CCIP-Read).
public struct ENSResolver: Sendable {
    /// ENS's own proxy, at the address viem uses.
    static let universalResolver = Address(literal: "0xeEeEEEeE14D718C2B47D9923Deab1335E144EeEe")
    /// Asks the resolver to leave a batch of gateway requests to us, rather than to a server that
    /// would see them all.
    private static let localGateway = "x-batch-gateway:true"
    private static let maxLookups = 4
    private static let maxGatewayRequests = 16

    private static let resolve = ABI.selector("resolveWithGateways(bytes,bytes,string[])")
    private static let addr = ABI.selector("addr(bytes32)")
    private static let offchainLookup = ABI.selector("OffchainLookup(address,string[],bytes,bytes4,bytes)")
    private static let batchQuery = ABI.selector("query((address,string[],bytes)[])")
    private static let gatewayError = ABI.selector("Error(string)")
    /// The resolver's ways of saying the name isn't set up.
    private static let notFound: Set<Data> = [
        ABI.selector("ResolverNotFound(bytes)"),
        ABI.selector("ResolverNotContract(bytes,address)"),
        ABI.selector("UnsupportedResolverProfile(bytes4)"),
    ]

    private let rpc: any RPCCaller
    private let gateway: any CCIPGateway

    public init(rpc: any RPCCaller, gateway: any CCIPGateway = HTTPGateway()) {
        self.rpc = rpc
        self.gateway = gateway
    }

    public enum Failure: LocalizedError, Hashable, Sendable {
        case invalidName(String)
        case lookup(String)

        public var errorDescription: String? {
            switch self {
            case let .invalidName(name): "“\(name)” isn't a valid ENS name."
            case let .lookup(message): message
            }
        }
    }

    public struct Resolved: Hashable, Sendable {
        /// The name in its normal form, which is what the address belongs to.
        public let name: String
        public let address: Address
    }

    /// Whether text could be an ENS name rather than an address: it has a dot with something on
    /// both sides.
    public static func looksLikeName(_ text: String) -> Bool {
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy { !$0.isEmpty } && !text.contains(where: \.isWhitespace)
    }

    /// The name's address, or nil if it has none. It runs off the main thread: the first name loads
    /// ENS's character tables, which takes a while.
    @concurrent public func resolve(_ text: String) async throws -> Resolved? {
        let name = try Self.normalized(text)
        let query = ABI.call(Self.addr, [.fixed(Self.node(of: name))])
        let call = ContractCall(Self.universalResolver, Self.resolve, [
            .bytes(try Self.wireFormat(of: name)), .bytes(query), .array([.string(Self.localGateway)]),
        ])
        guard let answer = try await run(call, lookups: 0) else { return nil }
        let outer = try answer.decoded([.bytes, .address])
        guard let inner = outer[0].data, inner.count >= 32 else { return nil }
        let address = try inner.decodedAddress()
        return address == .zero ? nil : Resolved(name: name, address: address)
    }

    /// ENSIP-15 normalization, which rejects look-alike names.
    static func normalized(_ text: String) throws(Failure) -> String {
        do {
            let name = try text.ensNormalized()
            guard looksLikeName(name) else { throw Failure.invalidName(text) }
            return name
        } catch {
            throw .invalidName(text)
        }
    }

    static func node(of name: String) -> Data {
        name.split(separator: ".").reversed().reduce(Data(count: 32)) { keccak256($0 + keccak256(String($1))) }
    }

    /// The name as DNS writes it: each label with its length in front, then a zero.
    static func wireFormat(of name: String) throws(Failure) -> Data {
        var data = Data()
        for label in name.split(separator: ".") {
            guard label.utf8.count <= 255 else { throw .invalidName(name) }
            data.append(UInt8(label.utf8.count))
            data.append(contentsOf: label.utf8)
        }
        data.append(0)
        return data
    }

    // MARK: - CCIP-Read

    /// Runs a resolver call, going to a gateway when the resolver says the answer is off-chain. Nil
    /// when it says the name isn't set up.
    private func run(_ call: ContractCall, lookups: Int) async throws -> Data? {
        do {
            return try await rpc.call(call)
        } catch let failure as RPCFailure {
            guard let data = failure.revertData, data.count >= 4 else { throw failure }
            let selector = Data(data.prefix(4))
            if Self.notFound.contains(selector) { return nil }
            guard selector == Self.offchainLookup else {
                throw Failure.lookup("The name's resolver returned an error.")
            }
            guard lookups < Self.maxLookups else { throw Failure.lookup("The name's resolver kept sending the lookup elsewhere.") }
            let fields = try Data(data.dropFirst(4)).decoded([.address, .array(.string), .bytes, .fixed(4), .bytes])
            guard let sender = fields[0].address, sender == call.to, let urls = fields[1].array?.compactMap(\.string),
                  let request = fields[2].data, let callback = fields[3].data, let extra = fields[4].data
            else { throw Failure.lookup("The name's resolver sent a lookup that makes no sense.") }
            let answer = try await ask(urls, sender: sender, data: request)
            return try await run(ContractCall(call.to, callback, [.bytes(answer), .bytes(extra)]), lookups: lookups + 1)
        }
    }

    private func ask(_ urls: [String], sender: Address, data: Data) async throws -> Data {
        guard urls.contains(Self.localGateway) else { return try await gateway.request(urls, sender: sender, data: data) }
        // A batch: ask each gateway here, and hand back the answers as the resolver's own gateway would.
        guard data.prefix(4) == Self.batchQuery,
              let queries = try Data(data.dropFirst(4)).decoded([.array(.tuple([.address, .array(.string), .bytes]))])[0].array,
              queries.count <= Self.maxGatewayRequests
        else { throw Failure.lookup("The name's resolver sent a lookup that makes no sense.") }
        var failures: [ABI.Value] = []
        var responses: [ABI.Value] = []
        for query in queries {
            guard let fields = query.tuple, let sender = fields[0].address, let urls = fields[1].array?.compactMap(\.string), let data = fields[2].data else { continue }
            do {
                responses.append(.bytes(try await gateway.request(urls, sender: sender, data: data)))
                failures.append(.bool(false))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                responses.append(.bytes(ABI.call(Self.gatewayError, [.string(error.localizedDescription)])))
                failures.append(.bool(true))
            }
        }
        return ABI.encode([.array(failures), .array(responses)])
    }
}

/// Fetches an off-chain answer for a resolver.
public protocol CCIPGateway: Sendable {
    func request(_ urls: [String], sender: Address, data: Data) async throws -> Data
}

public struct HTTPGateway: CCIPGateway {
    private let session: URLSession
    private static let maxResponse = 1 << 20

    public init(session: URLSession = RPCClient.makeSession()) {
        self.session = session
    }

    public func request(_ urls: [String], sender: Address, data: Data) async throws -> Data {
        var failure = ENSResolver.Failure.lookup("The name's gateway can't be used.")
        for template in urls.prefix(4) {
            // The resolver's contract picks the URL, so it only gets to pick a public web address.
            let filled = template.replacing("{sender}", with: sender.lowercased).replacing("{data}", with: data.hex)
            guard let url = URL(string: filled), url.scheme == "https", let host = url.host(), Self.isPublic(host) else { continue }
            var request = URLRequest(url: url, timeoutInterval: 10)
            if !template.contains("{data}") {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(["data": data.hex, "sender": sender.lowercased])
            }
            do {
                let (body, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let text = (try? JSONDecoder().decode(JSONValue.self, from: body))?["data"]?.string ?? String(decoding: body.prefix(Self.maxResponse), as: UTF8.self)
                if (200 ..< 300).contains(status), body.count <= Self.maxResponse, text.hasPrefix("0x"), let answer = Data(hexString: text) { return answer }
                failure = .lookup("The name's gateway, \(host), answered HTTP \(status).")
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                failure = .lookup("Couldn't reach the name's gateway, \(host).")
            }
        }
        throw failure
    }

    /// Whether a host is a name on the public web, rather than an IP address or a device nearby.
    static func isPublic(_ host: String) -> Bool {
        let labels = host.lowercased().split(separator: ".")
        guard labels.count >= 2, let last = labels.last, !host.contains(":") else { return false }
        return !["local", "localhost", "internal", "lan", "home", "arpa"].contains(last) && last.contains(where: \.isLetter)
    }
}
