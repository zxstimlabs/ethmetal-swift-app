import BigInt
import Foundation

/// Checks each pool against its Uniswap factory and its own tokens, once per server list. These
/// never change once written, so checking them now also holds for the past. It catches a server that
/// isn't Ethereum mainnet or makes answers up.
actor PoolVerifier {
    private let rpc: any RPCCaller
    private var checks: [Pool: Task<Void, any Error>] = [:]

    init(rpc: any RPCCaller) {
        self.rpc = rpc
    }

    func verify(_ pool: Pool) async throws {
        let check = checks[pool] ?? Task { [rpc] in try await Self.verify(pool, rpc: rpc) }
        checks[pool] = check
        do {
            try await check.value
        } catch {
            checks[pool] = nil
            throw error
        }
    }

    private static func verify(_ pool: Pool, rpc: any RPCCaller) async throws {
        func getter(_ signature: String) -> ContractCall { ContractCall(pool.address, ABI.selector(signature)) }
        let pair: [ABI.Value] = [.address(Mainnet.usdc), .address(Mainnet.weth)]
        let expected: [(what: String, call: ContractCall, address: Address)] = switch pool.kind {
        case .v3: [
            ("getPool", ContractCall(Mainnet.uniswapV3Factory, ABI.selector("getPool(address,address,uint24)"), pair + [.uint(500)]), pool.address),
            ("token0", getter("token0()"), Mainnet.usdc),
            ("token1", getter("token1()"), Mainnet.weth),
        ]
        case .v2: [
            ("getPair", ContractCall(Mainnet.uniswapV2Factory, ABI.selector("getPair(address,address)"), pair), pool.address),
            ("token0", getter("token0()"), Mainnet.usdc),
            ("token1", getter("token1()"), Mainnet.weth),
        ]
        case .v1: [
            ("getExchange", ContractCall(Mainnet.uniswapV1Factory, ABI.selector("getExchange(address)"), [.address(Mainnet.usdc)]), pool.address),
            ("tokenAddress", getter("tokenAddress()"), Mainnet.usdc),
            ("factoryAddress", getter("factoryAddress()"), Mainnet.uniswapV1Factory),
        ]
        }
        let results = try await rpc.call(expected.map(\.call), at: .latest)
        for (check, result) in zip(expected, results) {
            let actual = try result.get().decodedAddress()
            guard actual == check.address else {
                throw ETHPriceError("\(pool.label) failed its check", hint: "\(check.what) should be \(check.address), but the server says \(actual). It may not be Ethereum mainnet, or it's returning bad data.")
            }
        }
    }
}
