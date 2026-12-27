import Foundation

/// ETH's price in USDC at any moment since January 2019, worked out from Ethereum's own state.
/// Ported from ethmetal-web-app. It values ETH in the portfolio, and the same engine can value it at
/// any past date, which profit and tax reports will need.
public struct ETHPriceEngine: Sendable {
    private let rpc: any RPCCaller
    private let reader: PoolReader
    private let verifier: PoolVerifier

    public init(rpc: any RPCCaller) {
        self.rpc = rpc
        reader = PoolReader(rpc: rpc)
        verifier = PoolVerifier(rpc: rpc)
    }

    /// The price now.
    @concurrent public func latest() async throws -> PricePoint {
        async let point = reader.latestPoint()
        // Uniswap v3's pool is the one that answers, so it's the one to check.
        try await verifier.verify(.v3)
        let result = try await point
        if let pool = Pool.all.first(where: { $0.kind == result.pool }), pool != .v3 { try await verifier.verify(pool) }
        return result
    }

    /// The price at a time, in Unix seconds:
    ///
    /// 1. Find the last block at or before it.
    /// 2. Take the deepest pool that existed then, and check it against its factory.
    /// 3. Read its price from the state after that block, or without old state, from its last trade.
    @concurrent public func price(at target: Int, onProgress: @escaping @Sendable (PriceProgress) -> Void = { _ in }) async throws -> ETHPriceResult {
        let start = ContinuousClock.now
        onProgress(.findingBlock(probes: 0))
        let found: FoundBlock
        do {
            found = try await BlockSearch.lastBlock(atOrBefore: target, in: RPCBlockSource(rpc: rpc)) { onProgress(.findingBlock(probes: $0)) }
        } catch let failure as RPCFailure where failure.isPrunedHistory {
            throw ETHPriceError("This server has dropped its oldest blocks", hint: "So the date can't be matched to a block. Use an archive node. \(failure.localizedDescription)")
        }

        let pools = Pool.existing(at: found.block.number)
        guard !pools.isEmpty else {
            throw ETHPriceError("No ETH/USDC pool existed at block \(Units.grouped(found.block.number))", hint: "The first one was created at block \(Units.grouped(Pool.v1.createdAtBlock)).")
        }

        var skipped: [SkippedPool] = []
        for pool in pools {
            try Task.checkCancellation()
            try await verifier.verify(pool)
            do {
                let read = try await read(pool, at: found.block.number, onProgress: onProgress)
                return ETHPriceResult(
                    target: target,
                    block: found.block,
                    isHead: found.isHead,
                    probes: found.probes,
                    pool: pool,
                    reading: read.reading,
                    origin: read.origin,
                    price: read.price,
                    average: read.average,
                    skipped: skipped,
                    duration: start.duration(to: .now)
                )
            } catch let unusable as UnusablePool {
                skipped.append(SkippedPool(pool: pool, reason: unusable.reason))
            }
        }
        throw ETHPriceError("No pool had a usable price at block \(Units.grouped(found.block.number))", hint: skipped.map { "\($0.pool.label): \($0.reason)." }.joined(separator: " "))
    }

    private func read(_ pool: Pool, at block: Int, onProgress: @Sendable (PriceProgress) -> Void) async throws -> PoolReader.Read {
        do {
            onProgress(.reading(pool))
            return try await reader.state(of: pool, at: block)
        } catch let failure as RPCFailure where failure.isMissingState {
            onProgress(.readingEvents(pool))
            do {
                return try await reader.events(of: pool, before: block)
            } catch let logFailure as RPCFailure {
                throw ETHPriceError("This server has neither the state nor the events of block \(Units.grouped(block))", hint: "Use an archive node for this date. \(logFailure.localizedDescription)")
            }
        }
    }

    // MARK: - Chart

    /// Prices from `start` to now, at `intervals` + 1 evenly spaced times.
    ///
    /// There's no search for blocks: they're estimated from known points and the newest block, close
    /// enough for a chart, and each point brings back its exact time.
    @concurrent public func series(from start: Int, intervals: Int = 32) async throws -> PriceSeries {
        let began = ContinuousClock.now
        let head = try await RPCBlockSource(rpc: rpc).latest()
        let from = max(start, ETHPriceLimits.earliest)
        guard from < head.timestamp else { throw ETHPriceError("That range is empty") }

        let first = ChainAnchor(number: ETHPriceLimits.earliestBlock, timestamp: ETHPriceLimits.earliest)
        let known = ([first, ChainAnchors.mainnet.merge] + ChainAnchors.mainnet.checkpoints)
            .filter { $0.number >= first.number && $0.number < head.number }
            .sorted { $0.number < $1.number }
        let blocks = Self.sampleBlocks(
            through: known + [ChainAnchor(number: head.number, timestamp: head.timestamp)],
            from: from,
            to: head.timestamp,
            intervals: intervals
        )
        for pool in Pool.existing(at: blocks.last ?? 0) where pool == .v3 || (blocks.first ?? 0) < Pool.v3.createdAtBlock {
            try await verifier.verify(pool)
        }

        let samples = try await reader.points(at: blocks)
        let points = samples.compactMap { if case let .point(point) = $0 { point } else { nil } }
        let missing = samples.count { $0 == .missing }
        if points.isEmpty, missing > 0 {
            throw ETHPriceError("This server has no state that old", hint: "A chart reads the state at every point. Use an archive node, or a shorter range.")
        }
        return PriceSeries(points: points, missing: missing, duration: began.duration(to: .now))
    }

    /// Blocks at evenly spaced times, by straight lines between known points.
    static func sampleBlocks(through known: [ChainAnchor], from start: Int, to end: Int, intervals: Int) -> [Int] {
        guard let first = known.first, let last = known.last, known.count >= 2, intervals > 0 else { return [] }
        var blocks: [Int] = []
        var index = 0
        for step in 0 ... intervals {
            let time = start + (end - start) * step / intervals
            while index < known.count - 2, known[index + 1].timestamp <= time { index += 1 }
            let (a, b) = (known[index], known[index + 1])
            let block = b.timestamp == a.timestamp
                ? a.number
                : a.number + (time - a.timestamp) * (b.number - a.number) / (b.timestamp - a.timestamp)
            let bounded = min(max(block, first.number), last.number)
            if blocks.last != bounded { blocks.append(bounded) }
        }
        return blocks
    }

    // MARK: - Proof

    /// Proves the values behind a price against its block's state root.
    @concurrent public func prove(_ result: ETHPriceResult) async throws -> PriceProof {
        try await PriceProver(rpc: rpc).prove(result.reading, of: result.pool, in: result.block, origin: result.origin)
    }
}
