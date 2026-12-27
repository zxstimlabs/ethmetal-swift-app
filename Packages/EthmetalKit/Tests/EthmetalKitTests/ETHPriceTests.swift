import BigInt
import Foundation
import Testing
@testable import EthmetalKit

private let q96 = BigUInt(1) << 96

struct PoolMathTests {
    @Test func `v3's square root becomes a price`() {
        #expect(PoolMath.price(sqrtPriceX96: 20_000 * q96)?.perUnit == USD(2500))
        #expect(PoolMath.price(sqrtPriceX96: 50_000 * q96)?.perUnit == USD(400))
        #expect(PoolMath.price(sqrtPriceX96: 0) == nil)
    }

    @Test func `v1 and v2's reserves become a price`() throws {
        let ether = BigUInt(10).power(18)
        #expect(PoolMath.price(usdc: 2_500_000 * BigUInt(10).power(6), ether: 1000 * ether)?.perUnit == USD(2500))
        #expect(PoolMath.price(usdc: 1, ether: 0) == nil)
        // Reserves read at block 10,100,000, when ETH was about $213.
        let price = try #require(PoolMath.price(usdc: BigUInt("2459238db0", radix: 16)!, ether: BigUInt("27950f7d574a5d52d4", radix: 16)!))
        #expect(price.perUnit > USD(213) && price.perUnit < USD(214))
    }

    @Test func `ticks give Uniswap's own values`() {
        #expect(PoolMath.sqrtRatio(atTick: 0) == q96)
        #expect(PoolMath.sqrtRatio(atTick: -887_272) == 4_295_128_739)
        #expect(PoolMath.sqrtRatio(atTick: 887_272) == BigUInt("1461446703485210103287273052203988822378723970342"))
        #expect(PoolMath.sqrtRatio(atTick: 887_273) == nil)
    }

    /// Checks each constant without the others.
    @Test(arguments: 0 ..< 20) func `every factor is a power of 1.0001`(bit: Int) throws {
        let tick = -(1 << bit)
        let ratio = try #require(PoolMath.sqrtRatio(atTick: tick))
        let actual = try #require(Double(String(ratio))) / pow(2, 96)
        #expect(abs(actual / pow(1.0001, Double(tick) / 2) - 1) < 1e-9)
    }

    /// Ticks and prices read together from the pool, from May 2021 to late 2026.
    @Test(arguments: [
        (193_640, "1269165747759120555205429899998606"), (191_571, "1144465605143258280467652961203912"),
        (195_351, "1382537124844685226697955111740338"), (202_558, "1982244619494748261826333426841861"),
        (202_507, "1977194307287946707739091212969505"), (202_234, "1950377547303575102371563899111474"),
        (193_213, "1242346220384989294691111747609101"), (197_548, "1543052165869004215919172554023539"),
        (200_247, "1765959474864046520317530896909938"),
    ])
    func `real prices lie within their tick`(tick: Int, sqrtPrice: String) throws {
        let price = try #require(BigUInt(sqrtPrice))
        #expect(try #require(PoolMath.sqrtRatio(atTick: tick)) <= price)
        #expect(try #require(PoolMath.sqrtRatio(atTick: tick + 1)) > price)
    }

    @Test func `the mean tick rounds down, below zero too`() {
        #expect(PoolMath.meanTick(from: 0, to: 3601 * 1800 + 5, seconds: 1800) == 3601)
        #expect(PoolMath.meanTick(from: 0, to: -5, seconds: 1800) == -1)
        #expect(PoolMath.meanTick(from: 0, to: -3600, seconds: 1800) == -2)
    }
}

struct ChartSampleTests {
    private let start = ChainAnchor(number: 1000, timestamp: 10_000)
    private let head = ChainAnchor(number: 2000, timestamp: 22_000)

    @Test func `samples are evenly spaced and include both ends`() {
        #expect(ETHPriceEngine.sampleBlocks(through: [start, head], from: 10_000, to: 22_000, intervals: 4) == [1000, 1250, 1500, 1750, 2000])
    }

    @Test func `follows a change in block times`() {
        let middle = ChainAnchor(number: 2000, timestamp: 30_000)
        let end = ChainAnchor(number: 3000, timestamp: 42_000)
        let blocks = ETHPriceEngine.sampleBlocks(through: [start, middle, end], from: 10_000, to: 42_000, intervals: 8)
        #expect(blocks.contains(2000))
        #expect(blocks[1] == 1200)
        #expect(blocks[6] == 2333)
    }

    @Test func `never repeats a block`() {
        let blocks = ETHPriceEngine.sampleBlocks(through: [start, head], from: 10_000, to: 10_100, intervals: 60)
        #expect(Set(blocks).count == blocks.count)
        #expect(blocks.allSatisfy { (1000 ... 2000).contains($0) })
    }
}

/// Real `eth_getProof` answers from mainnet, captured by ethmetal-web-app.
struct ProofFixture: Decodable {
    struct Block: Decodable { let number, timestamp, hash, stateRoot: String }
    struct Proof: Decodable {
        struct Storage: Decodable { let key: String; let proof: [String] }
        let address: String
        let accountProof: [String]
        let storageProof: [Storage]
    }

    let block: Block
    let reading: [String: JSONValue]
    let proofs: [Proof]

    static let all: [String: ProofFixture] = {
        let url = Bundle.module.url(forResource: "proofs", withExtension: "json", subdirectory: "Fixtures")!
        return try! JSONDecoder().decode([String: ProofFixture].self, from: Data(contentsOf: url))
    }()

    var header: BlockHeader {
        BlockHeader(number: Int(block.number)!, timestamp: Int(block.timestamp)!, hash: Data(hexString: block.hash)!, stateRoot: Data(hexString: block.stateRoot)!)
    }

    private func number(_ key: String) -> BigUInt { BigUInt(reading[key]!.string!)! }

    var pool: Pool {
        switch reading["kind"]?.string {
        case "v3": .v3
        case "v2": .v2
        default: .v1
        }
    }

    var poolReading: PoolReading {
        switch pool.kind {
        case .v3: .v3(sqrtPriceX96: number("sqrtPriceX96"), tick: reading["tick"]!.int!, liquidity: number("liquidity"))
        case .v2: .v2(usdc: number("reserveUsdc"), weth: number("reserveWeth"))
        case .v1: .v1(usdc: number("reserveUsdc"), ether: number("reserveEth"))
        }
    }

    /// Replays the proofs. `edit` can tamper with one first.
    func server(edit: @escaping @Sendable ([String]) -> [String] = { $0 }) -> StubRPC {
        let proofs = proofs
        return StubRPC { request throws(RPCFailure) in
            guard request.method == "eth_getProof", let proof = proofs.first(where: { $0.address.lowercased() == request.params[0].string }) else { throw .offline }
            return [
                "accountProof": .array(edit(proof.accountProof).map(JSONValue.string)),
                "storageProof": .array(proof.storageProof.map { ["key": .string($0.key), "proof": .array($0.proof.map(JSONValue.string))] }),
            ]
        }
    }
}

struct ProofTests {
    @Test(arguments: ["v3", "v2", "v1"])
    func `real prices are proven from the state root`(kind: String) async throws {
        let fixture = try #require(ProofFixture.all[kind])
        let proof = try await PriceProver(rpc: fixture.server()).prove(fixture.poolReading, of: fixture.pool, in: fixture.header, origin: .state)
        #expect(proof.isValid)
        #expect(proof.checks.count == 2)
    }

    @Test func `a wrong reported value shows as a mismatch`() async throws {
        let fixture = try #require(ProofFixture.all["v2"])
        guard case let .v2(usdc, weth) = fixture.poolReading else { return }
        let proof = try await PriceProver(rpc: fixture.server()).prove(.v2(usdc: usdc + 1, weth: weth), of: .v2, in: fixture.header, origin: .state)
        #expect(!proof.isValid)
        #expect(proof.checks.map(\.isMatch) == [false, true])
    }

    @Test func `a changed byte anywhere breaks the proof`() async throws {
        let fixture = try #require(ProofFixture.all["v2"])
        for index in fixture.proofs[0].accountProof.indices {
            let server = fixture.server { nodes in
                var nodes = nodes
                var bytes = Data(hexString: nodes[index])!
                bytes[bytes.count / 2] ^= 1
                nodes[index] = bytes.hex
                return nodes
            }
            await #expect(throws: ProofFailure.self) {
                _ = try await PriceProver(rpc: server).prove(fixture.poolReading, of: .v2, in: fixture.header, origin: .state)
            }
        }
    }

    @Test func `another block's state root doesn't fit`() async throws {
        let fixture = try #require(ProofFixture.all["v2"])
        let other = try #require(ProofFixture.all["v1"]).header
        await #expect(throws: ProofFailure.self) {
            _ = try await PriceProver(rpc: fixture.server()).prove(fixture.poolReading, of: .v2, in: other, origin: .state)
        }
    }

    @Test func `a proof cut short is refused`() async throws {
        let fixture = try #require(ProofFixture.all["v2"])
        await #expect(throws: ProofFailure.self) {
            _ = try await PriceProver(rpc: fixture.server { Array($0.dropLast()) }).prove(fixture.poolReading, of: .v2, in: fixture.header, origin: .state)
        }
    }
}

/// A small stand-in for mainnet with the three pools, one block every 12 seconds from the Merge on.
struct FakeMainnet: Sendable {
    var head = 15_600_000
    var hasOldState = true
    var hasOldOracle = true
    var v3Liquidity = BigUInt(1000)
    var factoryPool = Pool.v3.address
    static let sqrtPrice = 20_000 * q96

    static func time(of block: Int) -> Int {
        let merge = ChainAnchors.mainnet.merge
        return block >= merge.number ? merge.timestamp + (block - merge.number) * 12 : merge.timestamp - (merge.number - block) * 13
    }

    func server() -> StubRPC {
        StubRPC { request throws(RPCFailure) in try answer(request) }
    }

    func answer(_ request: RPCRequest) throws(RPCFailure) -> JSONValue {
        switch request.method {
        case "eth_getBlockByNumber":
            let number = Self.number(request.params[0]) ?? head
            return ["number": .string("0x" + String(number, radix: 16)), "timestamp": .string("0x" + String(Self.time(of: number), radix: 16)),
                    "hash": .string(BigUInt(number).word.hex), "stateRoot": .string(BigUInt(number).word.hex)]
        case "eth_getLogs":
            let filter = request.params[0]
            guard let from = filter["fromBlock"].flatMap(Self.number), let to = filter["toBlock"].flatMap(Self.number) else { throw .offline }
            if to - from >= 10 { throw .rpc(host: "rpc.example", code: -32600, message: "eth_getLogs block range is too large: at most 10 blocks", data: nil) }
            // One swap, at a block that ends in 90.
            guard let block = (from ... to).last(where: { $0 % 100 == 90 }) else { return [] }
            let data = ABI.encode([.int(-5), .int(5), .uint(Self.sqrtPrice), .uint(77), .int(198_079)])
            return [["data": .string(data.hex), "blockNumber": .string("0x" + String(block, radix: 16)), "transactionHash": .string(BigUInt(block).word.hex)]]
        case "eth_call":
            guard let call = request.call else { throw .offline }
            if !hasOldState, Self.number(request.params[1]) != nil { throw .missingState }
            return .string(try read(call.to, call.data, block: Self.number(request.params[1]) ?? head).hex)
        default: throw .offline
        }
    }

    private static func number(_ tag: JSONValue) -> Int? {
        tag.string.flatMap { $0.hasPrefix("0x") ? Int($0.dropFirst(2), radix: 16) : nil }
    }

    private func read(_ to: Address, _ data: Data, block: Int) throws(RPCFailure) -> Data {
        switch (to, Data(data.prefix(4))) {
        case (Mainnet.multicall1, ABI.selector("aggregate((address,bytes)[])")):
            var results: [ABI.Value] = []
            for call in try Data(data.dropFirst(4)).decoded([.array(.tuple([.address, .bytes]))])[0].array ?? [] {
                results.append(.bytes(try read(call.tuple![0].address!, call.tuple![1].data!, block: block)))
            }
            return ABI.encode([.uint(BigUInt(block)), .array(results)])
        case (Mainnet.multicall1, ABI.selector("getCurrentBlockTimestamp()")): return BigUInt(Self.time(of: block)).word
        case (Mainnet.multicall1, _), (Mainnet.usdc, ERC20.balanceOf): return BigUInt(1).word
        case (Mainnet.uniswapV3Factory, _): return ABI.encode([.address(factoryPool)])
        case (Mainnet.uniswapV2Factory, _): return ABI.encode([.address(Pool.v2.address)])
        case (_, ABI.selector("token0()")): return ABI.encode([.address(Mainnet.usdc)])
        case (_, ABI.selector("token1()")): return ABI.encode([.address(Mainnet.weth)])
        case (Pool.v3.address, ABI.selector("slot0()")):
            return ABI.encode([.uint(Self.sqrtPrice), .int(198_079), .uint(1), .uint(2), .uint(2), .uint(0), .bool(true)])
        case (Pool.v3.address, ABI.selector("liquidity()")): return ABI.encode([.uint(v3Liquidity)])
        case (Pool.v3.address, ABI.selector("observe(uint32[])")):
            guard hasOldOracle else { throw .revert(ABI.call(Data([0x08, 0xC3, 0x79, 0xA0]), [.string("OLD")])) }
            return ABI.encode([.array([.int(0), .int(BigInt(198_079) * 1800)]), .array([.uint(0), .uint(0)])])
        case (Pool.v2.address, ABI.selector("getReserves()")):
            return ABI.encode([.uint(BigUInt(3_000) * BigUInt(10).power(9)), .uint(BigUInt(10).power(21)), .uint(0)])
        default: throw .revert(Data())
        }
    }
}

struct ETHPriceEngineTests {
    private let block = 15_550_123

    @Test func `prices a moment from the pool's state`() async throws {
        let result = try await ETHPriceEngine(rpc: FakeMainnet().server()).price(at: FakeMainnet.time(of: block) + 5)
        #expect(result.block.number == block)
        #expect(result.pool == .v3)
        #expect(result.price.perUnit == USD(2500))
        #expect(result.origin == .state)
        #expect(!result.isHead)
        guard case let .available(average, meanTick) = result.average else { Issue.record("no average"); return }
        #expect(meanTick == 198_079)
        #expect(average.perUnit > USD(2495) && average.perUnit < USD(2505))
    }

    @Test func `an oracle with too little history isn't a failure`() async throws {
        let result = try await ETHPriceEngine(rpc: FakeMainnet(hasOldOracle: false).server()).price(at: FakeMainnet.time(of: block))
        #expect(result.price.perUnit == USD(2500))
        #expect(result.average == .unavailable("The pool's oracle had less than 30 minutes of history at this block."))
    }

    @Test func `without old state, the last trade gives the price`() async throws {
        let result = try await ETHPriceEngine(rpc: FakeMainnet(hasOldState: false).server()).price(at: FakeMainnet.time(of: block))
        #expect(result.price.perUnit == USD(2500))
        guard case let .event(name, eventBlock, _) = result.origin else { Issue.record("not from an event"); return }
        #expect(name == "Swap")
        #expect(eventBlock == 15_550_090)
    }

    @Test func `an unusable pool is skipped for the next, and that's said`() async throws {
        let result = try await ETHPriceEngine(rpc: FakeMainnet(v3Liquidity: 0).server()).price(at: FakeMainnet.time(of: block))
        #expect(result.pool == .v2)
        #expect(result.price.perUnit == USD(3000))
        #expect(result.skipped.map(\.pool) == [.v3])
    }

    @Test func `a pool its factory doesn't know is refused`() async {
        await #expect(throws: ETHPriceError.self) {
            _ = try await ETHPriceEngine(rpc: FakeMainnet(factoryPool: Example.dead).server()).price(at: FakeMainnet.time(of: block))
        }
    }

    @Test func `v1's thin reserves are flagged`() {
        #expect(PoolReading.v1(usdc: 99_999_000_000, ether: 1).isThin)
        #expect(!PoolReading.v2(usdc: 100_000_000_000, weth: 1).isThin)
        #expect(!PoolReading.v3(sqrtPriceX96: 1, tick: 0, liquidity: 1).isThin)
    }
}
