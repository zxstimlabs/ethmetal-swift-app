import Foundation

/// A price and where it came from.
public struct PriceQuote: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case uniswap(block: Int)
        case defiLlama
    }

    public let price: Price
    public let source: Source
    public let asOf: Date

    public init(price: Price, source: Source, asOf: Date) {
        self.price = price
        self.source = source
        self.asOf = asOf
    }
}

/// Prices tokens in dollars. A token it has no good price for is left out, never given a zero.
public protocol TokenPriceSource: Sendable {
    func prices(of assets: [Asset]) async throws -> [AssetID: PriceQuote]
}

/// DefiLlama's price API. It's free and needs no key. It learns which tokens are asked about, but no
/// addresses.
public struct DefiLlamaPrices: TokenPriceSource {
    /// Prices it's less sure of than this are left out. Its own scale runs from 0 to 1.
    static let minimumConfidence = Decimal(string: "0.8")!
    /// An older price says little about what a token is worth now.
    static let maximumAge: TimeInterval = 24 * 60 * 60
    private static let batchSize = 80
    private static let endpoint = URL(string: "https://coins.llama.fi/prices/current/")!

    private let session: URLSession
    private let now: @Sendable () -> Date

    public init(session: URLSession = RPCClient.makeSession(), now: @escaping @Sendable () -> Date = { .now }) {
        self.session = session
        self.now = now
    }

    public struct Failure: LocalizedError, Hashable, Sendable {
        public let message: String
        public var errorDescription: String? { message }
    }

    struct Response: Decodable {
        struct Coin: Decodable {
            let price: Decimal
            let timestamp: Double
            let confidence: Decimal?
            let decimals: Int?
        }

        let coins: [String: Coin]
    }

    @concurrent public func prices(of assets: [Asset]) async throws -> [AssetID: PriceQuote] {
        let keys = Dictionary(assets.compactMap { asset in Self.key(for: asset).map { ($0, asset) } }) { first, _ in first }
        let names = keys.keys.sorted()
        var quotes: [AssetID: PriceQuote] = [:]
        for start in stride(from: 0, to: names.count, by: Self.batchSize) {
            let batch = names[start ..< min(start + Self.batchSize, names.count)]
            quotes.merge(Self.quotes(in: try await fetch(Array(batch)), assets: keys, now: now())) { $1 }
        }
        return quotes
    }

    static func key(for asset: Asset) -> String? {
        guard let chain = Chain.with(asset.id.chain), let token = asset.id.token else { return nil }
        return "\(chain.priceSlug):\(token.lowercased)"
    }

    static func quotes(in response: Response, assets: [String: Asset], now: Date) -> [AssetID: PriceQuote] {
        var quotes: [AssetID: PriceQuote] = [:]
        for (key, coin) in response.coins {
            let asOf = Date(timeIntervalSince1970: coin.timestamp)
            guard let asset = assets[key.lowercased()],
                  coin.confidence ?? 1 >= minimumConfidence,
                  now.timeIntervalSince(asOf) <= maximumAge,
                  // Disagreeing about decimals means it isn't the token we think, or its price is off
                  // by powers of ten.
                  coin.decimals ?? asset.decimals == asset.decimals,
                  let price = Price(decimal: "\(coin.price)"), !price.isZero
            else { continue }
            quotes[asset.id] = PriceQuote(price: price, source: .defiLlama, asOf: asOf)
        }
        return quotes
    }

    private func fetch(_ keys: [String]) async throws -> Response {
        let url = Self.endpoint.appending(path: keys.joined(separator: ","))
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw Failure(message: "Couldn't reach coins.llama.fi for token prices: \(error.localizedDescription)")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure(message: "coins.llama.fi answered HTTP \(status) for token prices.") }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw Failure(message: "coins.llama.fi sent token prices that can't be read.")
        }
    }
}
