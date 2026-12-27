import Foundation

/// A blockchain's CAIP-2 name, such as "eip155:1". It also fits the chains to come: Bitcoin is
/// "bip122:000000000019d6689c085ae165831e93" and Solana "solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp".
public struct ChainID: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static func evm(_ number: Int) -> ChainID { ChainID(rawValue: "eip155:\(number)") }
}

extension ChainID: Codable, CodingKeyRepresentable {}

/// An EVM chain the app reads balances from.
public struct Chain: Identifiable, Hashable, Sendable {
    public let id: ChainID
    /// The number `eth_chainId` answers with.
    public let number: Int
    public let name: String
    public let explorer: URL
    /// The servers used without a custom one, in order of preference.
    public let endpoints: [Endpoint]
    /// This chain's wrapped ether, which is always worth one ether.
    public let wrappedEther: Address
    /// The chain's name in DefiLlama's price API.
    let priceSlug: String

    public static let ethereum = Chain(
        id: .evm(1),
        number: 1,
        name: "Ethereum",
        explorer: URL(string: "https://etherscan.io")!,
        endpoints: [
            Endpoint("https://rpc.zxstim.com/rpc/ethereum", batch: 50, history: true, proofs: true, isPrivate: true),
            Endpoint("https://rpc.mevblocker.io", batch: 50, history: true, proofs: true),
            Endpoint("https://ethereum-rpc.publicnode.com", batch: 50, history: false, proofs: false),
            Endpoint("https://gateway.tenderly.co/public/mainnet", batch: 10, history: true, proofs: false),
            Endpoint("https://eth.drpc.org", batch: 3, history: true, proofs: false),
        ],
        wrappedEther: Address(literal: "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        priceSlug: "ethereum"
    )

    public static let arbitrum = Chain(
        id: .evm(42161),
        number: 42161,
        name: "Arbitrum",
        explorer: URL(string: "https://arbiscan.io")!,
        endpoints: [
            Endpoint("https://rpc.zxstim.com/rpc/arbitrum", batch: 50, history: true, proofs: false, isPrivate: true),
            Endpoint("https://arbitrum-one-rpc.publicnode.com", batch: 50, history: false, proofs: false),
            Endpoint("https://arb1.arbitrum.io/rpc", batch: 20, history: false, proofs: false),
            Endpoint("https://arbitrum.drpc.org", batch: 3, history: false, proofs: false),
        ],
        wrappedEther: Address(literal: "0x82aF49447D8a07e3bd95BD0d56f35241523fBab1"),
        priceSlug: "arbitrum"
    )

    public static let base = Chain(
        id: .evm(8453),
        number: 8453,
        name: "Base",
        explorer: URL(string: "https://basescan.org")!,
        endpoints: [
            Endpoint("https://rpc.zxstim.com/rpc/base", batch: 50, history: true, proofs: false, isPrivate: true),
            Endpoint("https://base-rpc.publicnode.com", batch: 50, history: false, proofs: false),
            Endpoint("https://mainnet.base.org", batch: 20, history: false, proofs: false),
            Endpoint("https://base.drpc.org", batch: 3, history: false, proofs: false),
        ],
        wrappedEther: Address(literal: "0x4200000000000000000000000000000000000006"),
        priceSlug: "base"
    )

    /// Every chain the app knows, in the order it lists them.
    public static let all: [Chain] = [.ethereum, .arbitrum, .base]

    public static func with(_ id: ChainID) -> Chain? {
        all.first { $0.id == id }
    }

    public func explorerURL(for address: Address) -> URL {
        explorer.appending(path: "address/\(address.checksummed)")
    }

    public func explorerURL(forToken address: Address) -> URL {
        explorer.appending(path: "token/\(address.checksummed)")
    }

    public func explorerURL(forBlock number: Int) -> URL {
        explorer.appending(path: "block/\(number)")
    }
}

/// One JSON-RPC server and what it can do.
public struct Endpoint: Hashable, Sendable {
    public let url: URL
    /// The most calls it takes in one HTTP request.
    public let batchSize: Int
    /// Serves state at old blocks (an archive node).
    public let servesHistory: Bool
    /// Serves `eth_getProof` at old blocks.
    public let servesProofs: Bool
    /// ZxStim's own gateway, which keeps no logs and hides the caller from the provider behind it.
    public let isPrivate: Bool

    init(_ url: String, batch: Int, history: Bool, proofs: Bool, isPrivate: Bool = false) {
        self.init(url: URL(string: url)!, batchSize: batch, servesHistory: history, servesProofs: proofs, isPrivate: isPrivate)
    }

    init(url: URL, batchSize: Int, servesHistory: Bool, servesProofs: Bool, isPrivate: Bool) {
        self.url = url
        self.batchSize = batchSize
        self.servesHistory = servesHistory
        self.servesProofs = servesProofs
        self.isPrivate = isPrivate
    }

    /// A server the user typed in. What it can do isn't known, so it's asked for everything and its
    /// own errors are shown.
    public static func custom(_ url: URL) -> Endpoint {
        Endpoint(url: url, batchSize: 50, servesHistory: true, servesProofs: true, isPrivate: false)
    }

    /// The host alone. A server's URL often holds an API key, so the whole of it is never shown.
    public var host: String { url.host() ?? "the server" }

    /// Checks a URL typed as a custom server, and says what's wrong with it.
    public static func parse(_ text: String) -> Result<URL, InvalidURL> {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), url.host()?.isEmpty == false else {
            return .failure(InvalidURL(message: "That isn't a URL. It should look like https://…"))
        }
        // Plain HTTP would show every address to anyone on the network. A node on this device or the
        // local network is the exception, as iOS's own rule is.
        let host = url.host() ?? ""
        let isLocal = host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".local")
        guard scheme == "https" || (scheme == "http" && isLocal) else {
            return .failure(InvalidURL(message: "Use an https:// URL. http:// only works for a node on this device or a .local name."))
        }
        return .success(url)
    }

    public struct InvalidURL: Error, Hashable, Sendable {
        public let message: String
    }
}
