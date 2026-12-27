import BigInt
import Foundation

/// An asset's CAIP-19 name: the chain, then what it is there. "eip155:1/slip44:60" is ether on
/// Ethereum and "eip155:8453/erc20:0x8335…" is USDC on Base. It's a string so that saved data can
/// name assets this version doesn't know, such as bitcoin, "bip122:…/slip44:0".
public struct AssetID: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static func ether(on chain: ChainID) -> AssetID {
        AssetID(rawValue: "\(chain.rawValue)/slip44:60")
    }

    public static func token(_ address: Address, on chain: ChainID) -> AssetID {
        AssetID(rawValue: "\(chain.rawValue)/erc20:\(address.lowercased)")
    }

    public var chain: ChainID {
        ChainID(rawValue: String(rawValue.prefix { $0 != "/" }))
    }

    /// The token's contract. Nil for a chain's own currency.
    public var token: Address? {
        guard let marker = rawValue.range(of: "/erc20:") else { return nil }
        return try? Address(parsing: String(rawValue[marker.upperBound...]))
    }
}

extension AssetID: Codable, CodingKeyRepresentable {}

/// What an asset is called, and how to read its amounts.
public struct Asset: Identifiable, Hashable, Sendable, Codable {
    public let id: AssetID
    public let symbol: String
    public let name: String
    public let decimals: Int
    /// The same asset on other chains has the same group. Nil when it's on its own.
    public let group: String?
    /// On the bundled list, rather than added by its address.
    public let isListed: Bool

    public init(id: AssetID, symbol: String, name: String, decimals: Int, group: String? = nil, isListed: Bool) {
        self.id = id
        self.symbol = symbol
        self.name = name
        self.decimals = decimals
        self.group = group
        self.isListed = isListed
    }

    public static func ether(on chain: ChainID) -> Asset {
        Asset(id: .ether(on: chain), symbol: "ETH", name: "Ether", decimals: 18, group: "ether", isListed: true)
    }
}

/// An amount of an asset, in its smallest unit.
public struct Holding: Hashable, Sendable {
    public let asset: Asset
    public let amount: BigUInt

    public init(asset: Asset, amount: BigUInt) {
        self.asset = asset
        self.amount = amount
    }
}
