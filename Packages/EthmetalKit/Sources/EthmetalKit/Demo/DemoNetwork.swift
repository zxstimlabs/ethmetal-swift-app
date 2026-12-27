#if DEBUG
import BigInt
import Foundation

/// A made-up network for previews, screenshots and UI tests. It needs no internet, and its numbers are
/// invented. Debug builds only.
public struct DemoNetwork: RPCCaller {
    let chain: Chain
    let isDown: Bool

    private static let ether = BigUInt(10).power(18)

    /// Well-known development accounts (Hardhat's and Anvil's), so no one's real wallet is shown.
    public static let wallets = [
        Wallet(label: "Savings", address: Address(literal: "0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266")),
        Wallet(label: "Everyday", address: Address(literal: "0x70997970C51812dc3A010C7d01b50e0d17dc79C8")),
    ]
    /// What the name `demo.eth` points to.
    public static let named = Address(literal: "0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC")

    @MainActor
    public static func connections(settings: SettingsStore, down: Set<ChainID> = []) -> Connections {
        Connections(
            settings: settings,
            makeRPC: { chain, _ in DemoNetwork(chain: chain, isDown: down.contains(chain.id)) },
            tokenPriceSource: DemoPrices(isDown: down.count == Chain.all.count)
        )
    }

    public static func storage(wallets: [Wallet] = wallets) -> InMemoryStorage {
        struct File: Encodable {
            let version = 1
            let sources: [PortfolioSource]
            let customTokens: [Asset] = []
        }
        let file = File(sources: wallets.map(PortfolioSource.wallet))
        return InMemoryStorage(["portfolio": (try? JSONEncoder().encode(file)) ?? Data()])
    }

    /// Thousandths of a unit, by wallet, chain and symbol.
    private static let balances: [Address: [Int: [String: Int]]] = [
        wallets[0].address: [
            1: ["ETH": 12_480, "USDC": 8_250_400, "wstETH": 6_125, "WBTC": 214, "LINK": 320_000, "UNI": 145_500],
            42161: ["ETH": 1_204, "USDC": 1_900_000, "ARB": 2_400_000],
        ],
        wallets[1].address: [
            1: ["ETH": 842],
            42161: ["ETH": 310, "USDC": 412_050],
            8453: ["ETH": 655, "USDC": 1_260_750, "AERO": 900_000, "DEGEN": 41_000],
        ],
        named: [1: ["ETH": 1_000]],
    ]

    public func send(_ requests: [RPCRequest], needs _: RPCNeeds) async throws -> [Result<JSONValue, RPCFailure>] {
        try await Task.sleep(for: .milliseconds(150))
        return requests.map { request in Result { () throws(RPCFailure) in try answer(request) } }
    }

    private func answer(_ request: RPCRequest) throws(RPCFailure) -> JSONValue {
        if isDown { throw .unreachable(host: "demo.example", reason: "The Internet connection appears to be offline.") }
        switch request.method {
        case "eth_getBlockByNumber":
            let block = Self.number(request.params[0]) ?? Self.head
            return ["number": .string("0x" + String(block, radix: 16)), "timestamp": .string("0x" + String(Self.time(of: block), radix: 16)),
                    "hash": .string(keccak256("block \(block)").hex), "stateRoot": .string(keccak256("state \(block)").hex)]
        case "eth_getBalance":
            return .string(BigUInt(600).multiplied(by: Self.ether).quantity)
        case "eth_call":
            guard let to = request.params[0]["to"]?.string.flatMap({ try? Address(parsing: $0) }), let data = request.params[0]["data"]?.string.flatMap({ Data(hexString: $0) }),
                  let answer = try read(to, data, block: Self.number(request.params[1]) ?? Self.head)
            else { throw .rpc(host: "demo.example", code: 3, message: "execution reverted", data: nil) }
            return .string(answer.hex)
        default:
            throw .rpc(host: "demo.example", code: -32601, message: "the demo network can't do this", data: nil)
        }
    }

    private func read(_ to: Address, _ data: Data, block: Int) throws(RPCFailure) -> Data? {
        let selector = Data(data.prefix(4))
        let arguments = Data(data.dropFirst(4))
        switch (to, selector) {
        case (Multicall3.address, ABI.selector("aggregate3((address,bool,bytes)[])")):
            var results: [ABI.Value] = []
            for call in try arguments.decoded([.array(.tuple([.address, .bool, .bytes]))])[0].array ?? [] {
                let answer = try read(call.tuple?[0].address ?? .zero, call.tuple?[2].data ?? Data(), block: block)
                results.append(.tuple([.bool(answer != nil), .bytes(answer ?? Data())]))
            }
            return ABI.encode([.array(results)])
        case (Mainnet.multicall1, ABI.selector("aggregate((address,bytes)[])")):
            var results: [ABI.Value] = []
            for call in try arguments.decoded([.array(.tuple([.address, .bytes]))])[0].array ?? [] {
                results.append(.bytes(try read(call.tuple?[0].address ?? .zero, call.tuple?[1].data ?? Data(), block: block) ?? Data()))
            }
            return ABI.encode([.uint(BigUInt(block)), .array(results)])
        case (_, ABI.selector("getCurrentBlockTimestamp()")): return BigUInt(Self.time(of: block)).word
        case (_, ABI.selector("getEthBalance(address)")):
            let account = Address(bytes: arguments.suffix(20)) ?? .zero
            return (account == Pool.v1.address ? BigUInt(600) * Self.ether : balance("ETH", decimals: 18, of: account)).word
        case (_, ERC20.balanceOf): return balance(of: Address(bytes: arguments.suffix(20)) ?? .zero, token: to, block: block)
        case (Mainnet.uniswapV3Factory, _): return Pool.v3.address.word
        case (Mainnet.uniswapV2Factory, _): return Pool.v2.address.word
        case (Mainnet.uniswapV1Factory, _): return Pool.v1.address.word
        case (_, ABI.selector("token0()")): return Mainnet.usdc.word
        case (_, ABI.selector("token1()")): return Mainnet.weth.word
        case (_, ABI.selector("tokenAddress()")): return Mainnet.usdc.word
        case (_, ABI.selector("slot0()")):
            let price = Self.price(at: Self.time(of: block))
            return ABI.encode([.uint(Self.sqrtPrice(price)), .int(Self.tick(price)), .uint(1), .uint(2), .uint(2), .uint(0), .bool(true)])
        case (_, ABI.selector("liquidity()")): return BigUInt(1_000_000_000).word
        case (_, ABI.selector("observe(uint32[])")):
            return ABI.encode([.array([.int(0), .int(Self.tick(Self.price(at: Self.time(of: block) - 900)) * 1800)]), .array([.uint(0), .uint(0)])])
        case (_, ABI.selector("getReserves()")):
            return ABI.encode([.uint(BigUInt(Self.price(at: Self.time(of: block)) * 20_000 * 1e6)), .uint(20_000 * Self.ether), .uint(0)])
        case (ENSResolver.universalResolver, _):
            let isDemo = arguments.range(of: Data("demo".utf8)) != nil
            return ABI.encode([.bytes((isDemo ? Self.named : .zero).word), .address(.zero)])
        default: return nil
        }
    }

    // MARK: - Balances

    private func balance(of account: Address, token: Address, block: Int) -> Data? {
        if account == Pool.v1.address { return BigUInt(Self.price(at: Self.time(of: block)) * 600 * 1e6).word }
        guard let asset = TokenList.bundled.tokens(on: chain.id).first(where: { $0.id.token == token }) else { return nil }
        return balance(asset.symbol, decimals: asset.decimals, of: account).word
    }

    private func balance(_ symbol: String, decimals: Int, of account: Address) -> BigUInt {
        let thousandths = Self.balances[account]?[chain.number]?[symbol] ?? 0
        return BigUInt(thousandths) * BigUInt(10).power(decimals) / 1000
    }

    // MARK: - Time and price

    private static let anchors = ([ChainAnchor(number: ETHPriceLimits.earliestBlock, timestamp: ETHPriceLimits.earliest), ChainAnchors.mainnet.merge]
        + ChainAnchors.mainnet.checkpoints).sorted { $0.number < $1.number }

    private static var head: Int {
        let last = anchors[anchors.count - 1]
        return last.number + (Int(Date.now.timeIntervalSince1970) - last.timestamp) / 12
    }

    private static func time(of block: Int) -> Int {
        let last = anchors[anchors.count - 1]
        guard block < last.number, let next = anchors.firstIndex(where: { $0.number > block }), next > 0 else {
            return last.timestamp + (block - last.number) * 12
        }
        let (a, b) = (anchors[next - 1], anchors[next])
        return a.timestamp + (block - a.number) * (b.timestamp - a.timestamp) / (b.number - a.number)
    }

    private static func number(_ tag: JSONValue) -> Int? {
        tag.string.flatMap { $0.hasPrefix("0x") ? Int($0.dropFirst(2), radix: 16) : nil }
    }

    /// Waves on a slow climb.
    static func price(at time: Int) -> Double {
        let days = Double(time - ETHPriceLimits.earliest) / 86_400
        return 180 + days * 0.95 + 420 * (1 - cos(days / 210)) + 60 * sin(days / 11) + 14 * sin(days * 2.3)
    }

    private static func sqrtPrice(_ price: Double) -> BigUInt {
        BigUInt((1e12 / price).squareRoot() * 4_294_967_296) << 64
    }

    private static func tick(_ price: Double) -> BigInt {
        BigInt((log(1e12 / price) / log(1.0001)).rounded(.down))
    }
}

private extension Address {
    var word: Data { bytes.leftPadded(to: 32) }
}

struct DemoPrices: TokenPriceSource {
    let isDown: Bool

    private static let table = ["USDC": "0.9998", "WBTC": "64120.5", "LINK": "14.27", "UNI": "6.84", "ARB": "0.3412", "AERO": "0.7205"]

    func prices(of assets: [Asset]) async throws -> [AssetID: PriceQuote] {
        if isDown { throw DefiLlamaPrices.Failure(message: "Couldn't reach demo.example for token prices.") }
        var table = Self.table
        table["wstETH"] = String(Int(DemoNetwork.price(at: Int(Date.now.timeIntervalSince1970)) * 1.23))
        return Dictionary(assets.compactMap { asset in
            table[asset.symbol].flatMap(Price.init(decimal:)).map { (asset.id, PriceQuote(price: $0, source: .defiLlama, asOf: .now)) }
        }) { $1 }
    }
}
#endif
