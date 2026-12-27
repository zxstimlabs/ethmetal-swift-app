import Foundation

/// An address the user follows. The address is what's followed: an ENS name is looked up once, when
/// it's entered, and kept as a note.
public struct Wallet: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public var label: String
    public var address: Address
    public var ensName: String?
    public let addedAt: Date

    public init(id: UUID = UUID(), label: String, address: Address, ensName: String? = nil, addedAt: Date = .now) {
        self.id = id
        self.label = label
        self.address = address
        self.ensName = ensName
        self.addedAt = addedAt
    }
}

/// Somewhere balances come from. Wallets are the only kind so far. Exchange accounts, manual balances
/// and other chains' addresses will be more cases, each saved under its own `kind`.
public enum PortfolioSource: Hashable, Sendable {
    case wallet(Wallet)
    /// Saved by a newer version. It's kept as it is, so going back a version loses nothing.
    case unknown(JSONValue)
}

extension PortfolioSource: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind
    }

    private static let walletKind = "evm-address"

    public init(from decoder: any Decoder) throws {
        let kind = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .kind)
        self = kind == Self.walletKind ? .wallet(try Wallet(from: decoder)) : .unknown(try JSONValue(from: decoder))
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case let .wallet(wallet):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(Self.walletKind, forKey: .kind)
            try wallet.encode(to: encoder)
        case let .unknown(value):
            try value.encode(to: encoder)
        }
    }
}
