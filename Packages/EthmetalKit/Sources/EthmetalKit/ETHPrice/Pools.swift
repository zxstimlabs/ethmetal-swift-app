import BigInt
import Foundation

/// The Uniswap pools ETH is priced from, on Ethereum mainnet. Ported from ethmetal-web-app, which
/// checked every address and block against the chain. Each pool is checked again against its factory
/// before a price is read from it (`PoolVerifier`).
public struct Pool: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case v1, v2, v3
    }

    public let kind: Kind
    public let address: Address
    public let label: String
    public let createdAtBlock: Int
    public let createdAt: Int

    public static let v3 = Pool(
        kind: .v3,
        address: Address(literal: "0x88e6A0c2dDD26FEEb64F039a2c41296FcB3f5640"),
        label: "Uniswap v3 USDC/WETH 0.05%",
        createdAtBlock: 12_376_729,
        createdAt: 1_620_250_931
    )

    public static let v2 = Pool(
        kind: .v2,
        address: Address(literal: "0xB4e16d0168e52d35CaCD2c6185b44281Ec28C9Dc"),
        label: "Uniswap v2 USDC/WETH",
        createdAtBlock: 10_008_355,
        createdAt: 1_588_710_145
    )

    /// Its reserves are plain balances: the exchange's own ETH, and its USDC.
    public static let v1 = Pool(
        kind: .v1,
        address: Address(literal: "0x97deC872013f6B5fB443861090ad931542878126"),
        label: "Uniswap v1 USDC/ETH",
        createdAtBlock: 6_783_192,
        createdAt: 1_543_336_959
    )

    /// The deepest first.
    static let all: [Pool] = [.v3, .v2, .v1]

    /// The pools that existed at a block, the deepest first.
    static func existing(at block: Int) -> [Pool] {
        all.filter { $0.createdAtBlock <= block }
    }
}

enum Mainnet {
    static let usdc = Address(literal: "0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48")
    static let weth = Address(literal: "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2")

    static let uniswapV1Factory = Address(literal: "0xc0a47dFe034B400B47bDaD5FecDa2621de6c4d95")
    static let uniswapV2Factory = Address(literal: "0x5C69bEe701ef814a2B6a3EDD4B1652CB9cc5aA6f")
    static let uniswapV3Factory = Address(literal: "0x1F98431c8aD98523631AE4a59f267346ea31F984")

    /// MakerDAO's Multicall. Older than Multicall3 (June 2019, against March 2022), so a chart that
    /// goes back years can bundle its reads. Its `aggregate` fails if any call in it does, so only
    /// calls that can't fail go through it.
    static let multicall1 = Address(literal: "0xeefBa1e63905eF1D7ACbA5a8513c70307C1cE441")
    static let multicall1CreatedAtBlock = 7_929_876

    /// Storage slots, for state proofs.
    enum Slot {
        static let v3Slot0 = BigUInt(0)
        static let v3Liquidity = BigUInt(4)
        /// `reserve0` (112 bits), `reserve1` (112 bits), the last block's time (32 bits).
        static let v2Reserves = BigUInt(8)
        /// USDC's `balances` mapping. The top bit of a balance is a blacklist flag.
        static let usdcBalances = BigUInt(9)
    }
}

public enum ETHPriceLimits {
    /// The first block where a pool held both ETH and USDC: Uniswap v1's first deposit,
    /// 2019-01-21 03:26:38 UTC. Nothing can be priced before it.
    public static let earliestBlock = 7_101_817
    public static let earliest = 1_548_041_198

    /// With less USDC than this, a v1 or v2 pool's price can be stale or moved by one swap.
    public static let thinPoolUSDC = BigUInt(100_000) * BigUInt(1_000_000)
}

/// A block whose time is known.
struct ChainAnchor: Hashable, Sendable {
    let number: Int
    let timestamp: Int
}

/// Known points that narrow the search from a time to a block. A block that's returned always comes
/// from the server; these only bound where to look.
struct ChainAnchors: Sendable {
    /// Block 1. Genesis has timestamp 0, which would skew interpolation.
    var first: ChainAnchor
    /// The first proof-of-stake block. After it, blocks land on 12-second slots.
    var merge: ChainAnchor
    var slotSeconds = 12
    var checkpoints: [ChainAnchor] = []

    static let mainnet = ChainAnchors(
        first: ChainAnchor(number: 1, timestamp: 1_438_269_988),
        merge: ChainAnchor(number: 15_537_394, timestamp: 1_663_224_179),
        checkpoints: quarters
    )

    /// The last block at or before the start of each quarter, UTC. History doesn't change, so these
    /// never go stale; later times interpolate up to the newest block.
    private static let quarters = [
        ChainAnchor(number: 6_988_614, timestamp: 1_546_300_782), // 2018-12-31T23:59:42Z
        ChainAnchor(number: 7_479_256, timestamp: 1_554_076_786), // 2019-03-31T23:59:46Z
        ChainAnchor(number: 8_062_292, timestamp: 1_561_939_196), // 2019-06-30T23:59:56Z
        ChainAnchor(number: 8_653_171, timestamp: 1_569_888_000), // 2019-10-01T00:00:00Z
        ChainAnchor(number: 9_193_265, timestamp: 1_577_836_785), // 2019-12-31T23:59:45Z
        ChainAnchor(number: 9_782_601, timestamp: 1_585_699_197), // 2020-03-31T23:59:57Z
        ChainAnchor(number: 10_370_273, timestamp: 1_593_561_580), // 2020-06-30T23:59:40Z
        ChainAnchor(number: 10_966_873, timestamp: 1_601_510_385), // 2020-09-30T23:59:45Z
        ChainAnchor(number: 11_565_019, timestamp: 1_609_459_200), // 2021-01-01T00:00:00Z
        ChainAnchor(number: 12_150_244, timestamp: 1_617_235_197), // 2021-03-31T23:59:57Z
        ChainAnchor(number: 12_738_508, timestamp: 1_625_097_591), // 2021-06-30T23:59:51Z
        ChainAnchor(number: 13_330_090, timestamp: 1_633_046_400), // 2021-10-01T00:00:00Z
        ChainAnchor(number: 13_916_165, timestamp: 1_640_995_189), // 2021-12-31T23:59:49Z
        ChainAnchor(number: 14_497_033, timestamp: 1_648_771_196), // 2022-03-31T23:59:56Z
        ChainAnchor(number: 15_053_226, timestamp: 1_656_633_600), // 2022-07-01T00:00:00Z
        ChainAnchor(number: 15_649_594, timestamp: 1_664_582_399), // 2022-09-30T23:59:59Z
        ChainAnchor(number: 16_308_189, timestamp: 1_672_531_199), // 2022-12-31T23:59:59Z
        ChainAnchor(number: 16_950_602, timestamp: 1_680_307_199), // 2023-03-31T23:59:59Z
        ChainAnchor(number: 17_595_509, timestamp: 1_688_169_599), // 2023-06-30T23:59:59Z
        ChainAnchor(number: 18_251_964, timestamp: 1_696_118_399), // 2023-09-30T23:59:59Z
        ChainAnchor(number: 18_908_894, timestamp: 1_704_067_199), // 2023-12-31T23:59:59Z
        ChainAnchor(number: 19_557_288, timestamp: 1_711_929_599), // 2024-03-31T23:59:59Z
        ChainAnchor(number: 20_207_948, timestamp: 1_719_791_999), // 2024-06-30T23:59:59Z
        ChainAnchor(number: 20_866_918, timestamp: 1_727_740_799), // 2024-09-30T23:59:59Z
        ChainAnchor(number: 21_525_890, timestamp: 1_735_689_599), // 2024-12-31T23:59:59Z
        ChainAnchor(number: 22_170_334, timestamp: 1_743_465_599), // 2025-03-31T23:59:59Z
        ChainAnchor(number: 22_820_673, timestamp: 1_751_327_999), // 2025-06-30T23:59:59Z
        ChainAnchor(number: 23_479_243, timestamp: 1_759_276_799), // 2025-09-30T23:59:59Z
        ChainAnchor(number: 24_136_052, timestamp: 1_767_225_599), // 2025-12-31T23:59:59Z
        ChainAnchor(number: 24_781_026, timestamp: 1_775_001_599), // 2026-03-31T23:59:59Z
        ChainAnchor(number: 25_433_938, timestamp: 1_782_863_999), // 2026-06-30T23:59:59Z
        ChainAnchor(number: 26_093_737, timestamp: 1_790_812_799), // 2026-09-30T23:59:59Z
    ]
}
