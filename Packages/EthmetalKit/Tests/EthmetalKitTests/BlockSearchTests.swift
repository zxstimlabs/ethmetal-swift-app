import Foundation
import Synchronization
import Testing
@testable import EthmetalKit

/// A made-up chain shaped like mainnet: genesis at time 0, proof-of-work blocks 1 to 40 seconds apart
/// with a slow stretch, then proof-of-stake ones on 12-second slots, some of them missed.
private struct FakeChain: BlockSource {
    let times: [Int]
    let anchors: ChainAnchors

    init(seed: UInt64, workBlocks: Int, stakeBlocks: Int) {
        var random = SeededGenerator(seed: seed)
        var times = [0, 1_438_269_988]
        for index in 2 ... workBlocks {
            let isSlow = index > workBlocks * 6 / 10 && index < workBlocks * 7 / 10
            times.append(times[index - 1] + (isSlow ? Int.random(in: 20 ..< 40, using: &random) : Int.random(in: 1 ... 26, using: &random)))
        }
        let merge = times.count
        times.append(times[merge - 1] + 17)
        for _ in 1 ..< stakeBlocks {
            var slots = 1
            while Int.random(in: 0 ..< 100, using: &random) < 3 { slots += 1 }
            times.append(times[times.count - 1] + 12 * slots)
        }
        self.times = times
        anchors = ChainAnchors(first: ChainAnchor(number: 1, timestamp: times[1]), merge: ChainAnchor(number: merge, timestamp: times[merge]))
    }

    func header(_ number: Int) -> BlockHeader {
        BlockHeader(number: number, timestamp: times[number], hash: Data(count: 32), stateRoot: Data(count: 32))
    }

    func latest() async throws -> BlockHeader { header(times.count - 1) }

    func block(_ number: Int) async throws -> BlockHeader {
        try #require(times.indices.contains(number))
        return header(number)
    }

    /// The answer by plain halving.
    func expected(_ time: Int) -> Int {
        var low = 0
        var high = times.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if times[middle] <= time { low = middle } else { high = middle - 1 }
        }
        return low
    }
}

struct BlockSearchTests {
    private static let chain = FakeChain(seed: 42, workBlocks: 200_000, stakeBlocks: 300_000)
    private var chain: FakeChain { Self.chain }

    @Test func `finds the same block as plain halving, before and after the Merge`() async throws {
        var random = SeededGenerator(seed: 7)
        var most = 0
        for _ in 0 ..< 400 {
            let time = Int.random(in: chain.times[1] ..< chain.times.last!, using: &random)
            let found = try await BlockSearch.lastBlock(atOrBefore: time, in: chain, anchors: chain.anchors)
            #expect(found.block.number == chain.expected(time))
            most = max(most, found.probes)
        }
        // Halving alone takes about 19.
        #expect(most <= 30)
    }

    @Test(arguments: [1, 2, 1000, 150_000, 199_999, 200_000, 200_001, 350_000])
    func `a block's own second, and the one before`(number: Int) async throws {
        let time = chain.times[number]
        #expect(try await BlockSearch.lastBlock(atOrBefore: time, in: chain, anchors: chain.anchors).block.number == number)
        #expect(try await BlockSearch.lastBlock(atOrBefore: time - 1, in: chain, anchors: chain.anchors).block.number == chain.expected(time - 1))
    }

    @Test func `a time in a missed slot gives the block before it`() async throws {
        let number = try #require((chain.anchors.merge.number + 1 ..< chain.times.count).first { chain.times[$0] - chain.times[$0 - 1] > 12 })
        let found = try await BlockSearch.lastBlock(atOrBefore: chain.times[number - 1] + 13, in: chain, anchors: chain.anchors)
        #expect(found.block.number == number - 1)
    }

    @Test func `at or after the newest block, it's the newest`() async throws {
        let found = try await BlockSearch.lastBlock(atOrBefore: chain.times.last! + 1000, in: chain, anchors: chain.anchors)
        #expect(found.isHead)
        #expect(found.block.number == chain.times.count - 1)
    }

    @Test func `before block 1, it's genesis`() async throws {
        #expect(try await BlockSearch.lastBlock(atOrBefore: 5, in: chain, anchors: chain.anchors).block.number == 0)
    }

    @Test func `known blocks make it quicker and no less right`() async throws {
        var anchors = chain.anchors
        anchors.checkpoints = stride(from: 10_000, to: 480_000, by: 25_000).map { ChainAnchor(number: $0, timestamp: chain.times[$0]) }
        var random = SeededGenerator(seed: 5)
        var with = 0
        var without = 0
        for _ in 0 ..< 300 {
            let time = Int.random(in: chain.times[1] ..< chain.times.last!, using: &random)
            let quick = try await BlockSearch.lastBlock(atOrBefore: time, in: chain, anchors: anchors)
            let slow = try await BlockSearch.lastBlock(atOrBefore: time, in: chain, anchors: chain.anchors)
            #expect(quick.block.number == chain.expected(time))
            with += quick.probes
            without += slow.probes
        }
        #expect(with < without)
        for checkpoint in anchors.checkpoints {
            #expect(try await BlockSearch.lastBlock(atOrBefore: checkpoint.timestamp, in: chain, anchors: anchors).block.number == checkpoint.number)
        }
    }

    @Test func `refuses a server whose history isn't Ethereum's`() async throws {
        var anchors = chain.anchors
        // A known block that this chain has at a later time.
        anchors.checkpoints = [ChainAnchor(number: 100_000, timestamp: chain.times[100_000] - 500)]
        await #expect(throws: ETHPriceError.self) {
            _ = try await BlockSearch.lastBlock(atOrBefore: chain.times[100_000] - 400, in: chain, anchors: anchors)
        }
    }

    @Test func `the bundled known blocks are in order`() {
        let points = ChainAnchors.mainnet.checkpoints
        #expect(points.count == 32)
        #expect(zip(points, points.dropFirst()).allSatisfy { $0.number < $1.number && $0.timestamp < $1.timestamp })
    }
}
