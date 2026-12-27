import Foundation
import Observation

/// Everything the app's screens share.
@MainActor
@Observable
public final class AppModel {
    public let store: PortfolioStore
    public let settings: SettingsStore
    public let connections: Connections
    public let portfolio: PortfolioModel
    public let ethPrice: ETHPriceModel

    public init(storage: any DataStorage, makeConnections: (SettingsStore) -> Connections = { Connections(settings: $0) }) {
        store = PortfolioStore(storage: storage)
        settings = SettingsStore(storage: storage)
        connections = makeConnections(settings)
        portfolio = PortfolioModel(store: store, settings: settings, connections: connections)
        ethPrice = ETHPriceModel(connections: connections)
    }
}
