import Foundation

/// The tokens whose balances are checked, besides the ones the user adds: the large ones on each chain.
/// Kept by hand. `tools/check-token-list.py` says what belongs on it and checks it against the chains.
public struct TokenList: Sendable {
    public let date: String
    public let tokens: [Asset]

    public static let bundled: TokenList = {
        guard let url = Bundle.module.url(forResource: "token-list", withExtension: "json"),
              let data = try? Data(contentsOf: url), let list = try? TokenList(json: data)
        else { preconditionFailure("The bundled token list is missing or broken") }
        return list
    }()

    private struct File: Decodable {
        struct Token: Decodable {
            let chain: Int
            let address: String
            let symbol: String
            let name: String
            let decimals: Int
            let group: String?
        }

        let date: String
        let tokens: [Token]
    }

    init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        date = file.date
        tokens = try file.tokens.map { token in
            Asset(
                id: .token(try Address(parsing: token.address), on: .evm(token.chain)),
                symbol: token.symbol,
                name: token.name,
                decimals: token.decimals,
                group: token.group,
                isListed: true
            )
        }
    }

    public func tokens(on chain: ChainID) -> [Asset] {
        tokens.filter { $0.id.chain == chain }
    }
}

/// Reads a token's own name, symbol and decimals, for one that isn't on the list.
public struct TokenLookup: Sendable {
    private let rpc: any RPCCaller
    private let chain: Chain

    public init(rpc: any RPCCaller, chain: Chain) {
        self.rpc = rpc
        self.chain = chain
    }

    public struct NotAToken: LocalizedError, Hashable, Sendable {
        public let message: String
        public var errorDescription: String? { message }
    }

    @concurrent public func token(at address: Address) async throws -> Asset {
        let bundle = Multicall3.bundle([ERC20.symbol, ERC20.name, ERC20.decimals].map { ContractCall(address, $0) })
        let results = try Multicall3.unbundle(await rpc.call(bundle), count: 3)
        guard let symbol = results[0].flatMap(Self.text), let decimals = try? results[2]?.decoded([.uint(8)])[0].uint else {
            throw NotAToken(message: "There's no token at this address on \(chain.name).")
        }
        return Asset(id: .token(address, on: chain.id), symbol: symbol, name: results[1].flatMap(Self.text) ?? symbol, decimals: Int(decimals), isListed: false)
    }

    /// A string, or the `bytes32` some early tokens such as MKR return. Contracts choose this text, so
    /// control characters and anything past a sensible length are dropped.
    static func text(_ data: Data) -> String? {
        let raw: String
        if data.count == 32 {
            raw = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
        } else if let string = try? data.decoded([.string])[0].string {
            raw = string
        } else {
            return nil
        }
        let visible = raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0) && $0.properties.generalCategory != .format }
        let text = String(String.UnicodeScalarView(visible)).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(40))
    }
}
