import Foundation
import Observation

public struct AppSettings: Hashable, Sendable {
    /// Chains whose balances are read.
    public var chains: Set<ChainID> = Set(Chain.all.map(\.id))
    /// The user's own servers, used alone for their chain.
    public var customServers: [ChainID: URL] = [:]
    /// Whether public servers step in when ZxStim's gateway can't answer.
    public var usesPublicServers = true
    /// Whether DefiLlama is asked for token prices.
    public var usesTokenPrices = true

    public init() {}

    public func endpoints(for chain: Chain) -> [Endpoint] {
        if let url = customServers[chain.id] { return [.custom(url)] }
        return usesPublicServers ? chain.endpoints : chain.endpoints.filter(\.isPrivate)
    }
}

extension AppSettings: Codable {
    private enum CodingKeys: CodingKey {
        case chains, customServers, usesPublicServers, usesTokenPrices
    }

    /// A setting that's missing gets its default, so files from older versions keep working.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        chains = try container.decodeIfPresent(Set<ChainID>.self, forKey: .chains) ?? chains
        customServers = try container.decodeIfPresent([ChainID: URL].self, forKey: .customServers) ?? customServers
        usesPublicServers = try container.decodeIfPresent(Bool.self, forKey: .usesPublicServers) ?? usesPublicServers
        usesTokenPrices = try container.decodeIfPresent(Bool.self, forKey: .usesTokenPrices) ?? usesTokenPrices
    }
}

@MainActor
@Observable
public final class SettingsStore {
    public var settings: AppSettings {
        didSet { if settings != oldValue { save() } }
    }
    public private(set) var problem: String?

    @ObservationIgnored private let storage: any DataStorage
    private static let key = "settings"

    public init(storage: any DataStorage) {
        self.storage = storage
        do {
            settings = try storage.load(Self.key).map { try JSONDecoder().decode(AppSettings.self, from: $0) } ?? AppSettings()
        } catch {
            settings = AppSettings()
            problem = "Your settings couldn't be read, so these are the defaults."
        }
    }

    /// The chains to read, in the app's order.
    public var chains: [Chain] {
        Chain.all.filter { settings.chains.contains($0.id) }
    }

    /// Turns a chain on or off. The last one stays on.
    public func setChain(_ chain: Chain, isOn: Bool) {
        if isOn {
            settings.chains.insert(chain.id)
        } else if chains.count > 1 {
            settings.chains.remove(chain.id)
        }
    }

    private func save() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
            try storage.save(encoder.encode(settings), for: Self.key)
            problem = nil
        } catch {
            problem = "Your settings couldn't be saved: \(error.localizedDescription)"
        }
    }
}
