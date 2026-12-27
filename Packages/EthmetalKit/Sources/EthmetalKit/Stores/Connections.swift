import Foundation

/// How the app reaches the network. Tests and demos swap the makers for ones that don't.
@MainActor
public final class Connections {
    public typealias RPCMaker = @MainActor (Chain, [Endpoint]) -> any RPCCaller

    private let settings: SettingsStore
    private let makeRPC: RPCMaker
    private let tokenPriceSource: any TokenPriceSource
    private let gateway: any CCIPGateway
    private var clients: [ChainID: (endpoints: [Endpoint], rpc: any RPCCaller)] = [:]
    private var engine: (endpoints: [Endpoint], engine: ETHPriceEngine)?

    public init(
        settings: SettingsStore,
        makeRPC: @escaping RPCMaker = { RPCClient(chain: $0, endpoints: $1) },
        tokenPriceSource: any TokenPriceSource = DefiLlamaPrices(),
        gateway: any CCIPGateway = HTTPGateway()
    ) {
        self.settings = settings
        self.makeRPC = makeRPC
        self.tokenPriceSource = tokenPriceSource
        self.gateway = gateway
    }

    /// The chain's client, made again when its servers change in Settings.
    public func rpc(for chain: Chain) -> any RPCCaller {
        let endpoints = settings.settings.endpoints(for: chain)
        if let client = clients[chain.id], client.endpoints == endpoints { return client.rpc }
        let rpc = makeRPC(chain, endpoints)
        clients[chain.id] = (endpoints, rpc)
        return rpc
    }

    public var ethPrice: ETHPriceEngine {
        let endpoints = settings.settings.endpoints(for: .ethereum)
        if let engine, engine.endpoints == endpoints { return engine.engine }
        let made = ETHPriceEngine(rpc: rpc(for: .ethereum))
        engine = (endpoints, made)
        return made
    }

    /// Nil when token prices are off.
    public var tokenPrices: (any TokenPriceSource)? {
        settings.settings.usesTokenPrices ? tokenPriceSource : nil
    }

    public var ens: ENSResolver {
        ENSResolver(rpc: rpc(for: .ethereum), gateway: gateway)
    }
}
