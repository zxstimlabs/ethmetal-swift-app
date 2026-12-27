import BigInt
import Foundation

/// Reads the pools' prices from the chain.
struct PoolReader: Sendable {
    let rpc: any RPCCaller

    private static let slot0 = ABI.selector("slot0()")
    private static let liquidity = ABI.selector("liquidity()")
    private static let observe = ABI.selector("observe(uint32[])")
    private static let getReserves = ABI.selector("getReserves()")
    private static let aggregate = ABI.selector("aggregate((address,bytes)[])")
    private static let blockTimestamp = ABI.selector("getCurrentBlockTimestamp()")
    private static let etherBalance = ABI.selector("getEthBalance(address)")

    private static let slot0Kinds: [ABI.Kind] = [.uint(160), .int(24), .uint(16), .uint(16), .uint(16), .uint(8), .bool]

    struct Read: Hashable, Sendable {
        let reading: PoolReading
        let origin: PriceOrigin
        let price: Price
        var average: AveragePrice?
    }

    // MARK: - State

    /// The price after a block, from the pool's state. Older blocks need an archive node.
    func state(of pool: Pool, at block: Int) async throws -> Read {
        switch pool.kind {
        case .v3:
            let results = try await rpc.call([
                ContractCall(pool.address, Self.slot0),
                ContractCall(pool.address, Self.liquidity),
                ContractCall(pool.address, Self.observe, [.array([.uint(BigUInt(AveragePrice.window)), .uint(0)])]),
            ], at: .number(block))
            let reading = try Self.v3Reading(slot0: results[0].get(), liquidity: results[1].get())
            return Read(reading: reading, origin: .state, price: try reading.price(), average: try Self.average(from: results[2]))
        case .v2:
            let reading = try Self.v2Reading(await rpc.call(ContractCall(pool.address, Self.getReserves), at: .number(block)))
            return Read(reading: reading, origin: .state, price: try reading.price())
        case .v1:
            let results = try await rpc.send([
                RPCRequest("eth_getBalance", [.string(pool.address.lowercased), BlockRef.number(block).tag]),
                ContractCall(Mainnet.usdc, ERC20.balanceOf, [.address(pool.address)]).request(at: .number(block)),
            ], needs: .history)
            guard let ether = try results[0].get().string.flatMap({ BigUInt(quantity: $0) }),
                  let usdc = try results[1].get().string.flatMap({ Data(hexString: $0) })
            else { throw RPCFailure.malformed(host: "The server", reason: "a balance isn't a number") }
            let reading = PoolReading.v1(usdc: try usdc.decodedUInt(), ether: ether)
            return Read(reading: reading, origin: .state, price: try reading.price())
        }
    }

    private static func v3Reading(slot0: Data, liquidity: Data) throws -> PoolReading {
        let fields = try slot0.decoded(slot0Kinds)
        guard let sqrtPrice = fields[0].uint, let tick = fields[1].int else { throw RPCFailure.malformed(host: "The server", reason: "slot0 is wrong") }
        return .v3(sqrtPriceX96: sqrtPrice, tick: Int(tick), liquidity: try liquidity.decoded([.uint(128)])[0].uint ?? 0)
    }

    private static func v2Reading(_ data: Data) throws -> PoolReading {
        let fields = try data.decoded([.uint(112), .uint(112), .uint(32)])
        // token0 is USDC and token1 WETH, which the verifier checks.
        return .v2(usdc: fields[0].uint ?? 0, weth: fields[1].uint ?? 0)
    }

    /// The oracle refuses with "OLD" while it has less history than the window, as it did until
    /// mid-2021. That's a fact about the block, not a failure.
    private static func average(from result: Result<Data, RPCFailure>) throws -> AveragePrice {
        switch result {
        case let .failure(failure) where failure.isRevert:
            return .unavailable(failure.revertReason == "OLD"
                ? "The pool's oracle had less than 30 minutes of history at this block."
                : "The pool's oracle refused: \(failure.revertReason ?? "no reason given").")
        case let .failure(failure): throw failure
        case let .success(data):
            let fields = try data.decoded([.array(.int(56)), .array(.uint(160))])
            guard let totals = fields[0].array, totals.count == 2, let start = totals[0].int, let end = totals[1].int,
                  let tick = PoolMath.meanTick(from: start, to: end, seconds: AveragePrice.window),
                  let price = PoolMath.sqrtRatio(atTick: tick).flatMap(PoolMath.price(sqrtPriceX96:))
            else { throw RPCFailure.malformed(host: "The server", reason: "the oracle's answer is wrong") }
            return .available(price, meanTick: tick)
        }
    }

    // MARK: - Events

    private static let swap = keccak256("Swap(address,address,int256,int256,uint160,uint128,int24)")
    private static let sync = keccak256("Sync(uint112,uint112)")

    /// The price from the last Swap (v3) or Sync (v2) at or before a block. It's the same price the
    /// state gives: v3's only moves on swaps, and v2 emits Sync whenever its reserves change. It works
    /// on nodes that dropped old state, as long as they kept the events.
    ///
    /// It looks back in windows, wider while it finds nothing and narrower when the server says a
    /// range is too big.
    func events(of pool: Pool, before block: Int, maxRequests: Int = 40) async throws -> Read {
        guard pool.kind != .v1 else {
            throw ETHPriceError("\(pool.label) needs a server with old state", hint: "Its events don't hold its reserves, so there's no other way to get this price. Use an archive node.")
        }
        var end = block
        var window = 10
        var widest = 2000
        var requests = 0
        while end >= pool.createdAtBlock {
            guard requests < maxRequests else {
                throw ETHPriceError("No trade found in the \(Units.grouped(block - end)) blocks before \(Units.grouped(block))", hint: "Stopped after \(maxRequests) requests.")
            }
            requests += 1
            try Task.checkCancellation()
            let start = max(end - window + 1, pool.createdAtBlock)
            do {
                if let read = try await lastEvent(of: pool, in: start ... end) { return read }
            } catch let failure as RPCFailure where failure.isLogRange && window > 1 {
                widest = window / 2
                window = widest
                continue
            }
            end = start - 1
            window = min(window * 2, widest)
        }
        throw UnusablePool(reason: "no trade between its creation and this block")
    }

    private func lastEvent(of pool: Pool, in blocks: ClosedRange<Int>) async throws -> Read? {
        let topic = pool.kind == .v3 ? Self.swap : Self.sync
        let value = try await rpc.send(RPCRequest("eth_getLogs", [[
            "address": .string(pool.address.lowercased),
            "topics": [.string(topic.hex)],
            "fromBlock": BlockRef.number(blocks.lowerBound).tag,
            "toBlock": BlockRef.number(blocks.upperBound).tag,
        ]]), needs: .history)
        guard let logs = value.array else { throw RPCFailure.malformed(host: "The server", reason: "logs aren't a list") }
        guard let log = logs.last else { return nil }
        guard let data = log["data"]?.string.flatMap({ Data(hexString: $0) }),
              let number = log["blockNumber"]?.string.flatMap({ Int($0.dropFirst(2), radix: 16) }),
              let transaction = log["transactionHash"]?.string.flatMap({ Data(hexString: $0) })
        else { throw RPCFailure.malformed(host: "The server", reason: "a log is missing its fields") }

        let reading: PoolReading
        if pool.kind == .v3 {
            let fields = try data.decoded([.int(256), .int(256), .uint(160), .uint(128), .int(24)])
            reading = .v3(sqrtPriceX96: fields[2].uint ?? 0, tick: Int(fields[4].int ?? 0), liquidity: fields[3].uint ?? 0)
        } else {
            let fields = try data.decoded([.uint(112), .uint(112)])
            reading = .v2(usdc: fields[0].uint ?? 0, weth: fields[1].uint ?? 0)
        }
        let origin = PriceOrigin.event(name: pool.kind == .v3 ? "Swap" : "Sync", block: number, transaction: transaction)
        return Read(reading: reading, origin: origin, price: try reading.price())
    }

    // MARK: - Points

    /// The call that reads the block's time and every pool that existed, in one go.
    private func pointCall(pools: [Pool]) -> ContractCall {
        let calls = [ContractCall(Mainnet.multicall1, Self.blockTimestamp)] + pools.flatMap(Self.calls)
        return ContractCall(Mainnet.multicall1, Self.aggregate, [.array(calls.map { .tuple([.address($0.to), .bytes($0.data)]) })])
    }

    private static func calls(for pool: Pool) -> [ContractCall] {
        switch pool.kind {
        case .v3: [ContractCall(pool.address, slot0), ContractCall(pool.address, liquidity)]
        case .v2: [ContractCall(pool.address, getReserves)]
        case .v1: [ContractCall(Mainnet.multicall1, etherBalance, [.address(pool.address)]), ContractCall(Mainnet.usdc, ERC20.balanceOf, [.address(pool.address)])]
        }
    }

    /// The first pool with a usable price wins. Nil if none had one.
    private func point(from data: Data, pools: [Pool]) throws -> PricePoint? {
        let fields = try data.decoded([.uint256, .array(.bytes)])
        guard let number = fields[0].uint.flatMap({ Int(exactly: $0) }), let results = fields[1].array?.compactMap(\.data),
              let timestamp = try results.first?.decodedUInt(), timestamp < 1 << 33,
              results.count == 1 + pools.reduce(0, { $0 + Self.calls(for: $1).count })
        else { throw RPCFailure.malformed(host: "The server", reason: "a chart point is incomplete") }
        var rest = results.dropFirst()
        for pool in pools {
            let values = Array(rest.prefix(Self.calls(for: pool).count))
            rest = rest.dropFirst(values.count)
            let reading: PoolReading = switch pool.kind {
            case .v3: try Self.v3Reading(slot0: values[0], liquidity: values[1])
            case .v2: try Self.v2Reading(values[0])
            case .v1: .v1(usdc: try values[1].decodedUInt(), ether: try values[0].decodedUInt())
            }
            guard let price = try? reading.price() else { continue }
            return PricePoint(block: number, timestamp: Int(timestamp), pool: pool.kind, price: price, reading: reading)
        }
        return nil
    }

    /// The price now, in one call.
    func latestPoint() async throws -> PricePoint {
        let data = try await rpc.call(pointCall(pools: Pool.all))
        guard let point = try point(from: data, pools: Pool.all) else { throw ETHPriceError("No pool has a usable price right now") }
        return point
    }

    enum Sample: Hashable, Sendable {
        case point(PricePoint)
        /// No pool had a usable price at the block.
        case noPrice
        /// The server has no state at the block.
        case missing
    }

    /// The price at each block: one call per block, all in one batch.
    func points(at blocks: [Int]) async throws -> [Sample] {
        // Before Multicall existed only the v1 exchange did, and it needs separate reads.
        let early = blocks.filter { $0 < Mainnet.multicall1CreatedAtBlock }
        let bundled = blocks.filter { $0 >= Mainnet.multicall1CreatedAtBlock }
        async let earlySamples = earlyPoints(at: early)
        let requests = bundled.map { pointCall(pools: Pool.existing(at: $0)).request(at: .number($0)) }
        let replies = try await rpc.send(requests, needs: .history)
        let samples = try zip(bundled, replies).map { block, reply -> Sample in
            try Self.sample(reply) { value in
                guard let data = value.string.flatMap({ Data(hexString: $0) }) else { throw RPCFailure.malformed(host: "The server", reason: "a call's result isn't hex") }
                return try point(from: data, pools: Pool.existing(at: block))
            }
        }
        return try await earlySamples + samples
    }

    private func earlyPoints(at blocks: [Int]) async throws -> [Sample] {
        let requests = blocks.flatMap { block in
            [
                RPCRequest("eth_getBlockByNumber", [BlockRef.number(block).tag, false]),
                RPCRequest("eth_getBalance", [.string(Pool.v1.address.lowercased), BlockRef.number(block).tag]),
                ContractCall(Mainnet.usdc, ERC20.balanceOf, [.address(Pool.v1.address)]).request(at: .number(block)),
            ]
        }
        let replies = try await rpc.send(requests, needs: .history)
        return try blocks.enumerated().map { index, block in
            let parts = replies[index * 3 ..< index * 3 + 3]
            // One missing part makes the whole point missing.
            let failure = parts.first { if case .failure = $0 { true } else { false } }
            let all: Result<JSONValue, RPCFailure> = if let failure { failure } else { .success(.array(try parts.map { try $0.get() })) }
            return try Self.sample(all) { value in
                guard let values = value.array, let timestamp = values[0]["timestamp"]?.string.flatMap({ Int($0.dropFirst(2), radix: 16) }),
                      let ether = values[1].string.flatMap({ BigUInt(quantity: $0) }), let usdc = values[2].string.flatMap({ Data(hexString: $0) })
                else { throw RPCFailure.malformed(host: "The server", reason: "a chart point is incomplete") }
                let reading = PoolReading.v1(usdc: try usdc.decodedUInt(), ether: ether)
                guard let price = try? reading.price() else { return nil }
                return PricePoint(block: block, timestamp: timestamp, pool: .v1, price: price, reading: reading)
            }
        }
    }

    private static func sample(_ reply: Result<JSONValue, RPCFailure>, read: (JSONValue) throws -> PricePoint?) throws -> Sample {
        switch reply {
        case let .failure(failure) where failure.isMissingState: .missing
        case let .failure(failure): throw failure
        case let .success(value): try read(value).map(Sample.point) ?? .noPrice
        }
    }
}
