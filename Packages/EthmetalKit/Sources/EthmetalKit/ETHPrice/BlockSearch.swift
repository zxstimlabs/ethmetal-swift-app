import Foundation

public struct BlockHeader: Hashable, Sendable {
    public let number: Int
    public let timestamp: Int
    public let hash: Data
    public let stateRoot: Data
}

/// Where the search gets blocks from.
protocol BlockSource: Sendable {
    func latest() async throws -> BlockHeader
    func block(_ number: Int) async throws -> BlockHeader
}

struct RPCBlockSource: BlockSource {
    let rpc: any RPCCaller

    func latest() async throws -> BlockHeader {
        try header(from: await rpc.send(RPCRequest("eth_getBlockByNumber", ["latest", false])))
    }

    func block(_ number: Int) async throws -> BlockHeader {
        let block = BlockRef.number(number)
        return try header(from: await rpc.send(RPCRequest("eth_getBlockByNumber", [block.tag, false]), needs: block.needs))
    }

    private func header(from value: JSONValue) throws -> BlockHeader {
        func integer(_ key: String, below limit: Int) -> Int? {
            value[key]?.string.flatMap { Int($0.dropFirst(2), radix: 16) }.flatMap { (0 ..< limit).contains($0) ? $0 : nil }
        }
        // The limits keep the search's arithmetic inside 64 bits whatever a server says. Mainnet
        // reaches them in some hundreds of years.
        guard let number = integer("number", below: 1 << 30), let timestamp = integer("timestamp", below: 1 << 33),
              let hash = value["hash"]?.string.flatMap({ Data(hexString: $0) }), hash.count == 32,
              let stateRoot = value["stateRoot"]?.string.flatMap({ Data(hexString: $0) }), stateRoot.count == 32
        else {
            throw RPCFailure.malformed(host: "The server", reason: value == .null ? "it doesn't have that block" : "a block is missing its fields")
        }
        return BlockHeader(number: number, timestamp: timestamp, hash: hash, stateRoot: stateRoot)
    }
}

struct FoundBlock: Hashable, Sendable {
    let block: BlockHeader
    /// Blocks fetched to find it, besides the newest.
    let probes: Int
    /// The time is at or after the newest block, so `block` is that one.
    let isHead: Bool
}

enum BlockSearch {
    /// Finds the last block at or before a time, in Unix seconds.
    ///
    /// It's right because of one thing it always keeps true, using real block times:
    /// `time(low) <= target < time(high)`. It's quick because it picks good places to look: it
    /// interpolates between the two, and halves the gap instead whenever that doesn't. Nothing
    /// assumes a block time, so if slots change length this gets slower, not wrong.
    static func lastBlock(
        atOrBefore target: Int,
        in source: some BlockSource,
        anchors: ChainAnchors = .mainnet,
        onProbe: @Sendable (Int) -> Void = { _ in }
    ) async throws -> FoundBlock {
        let head = try await source.latest()
        if target >= head.timestamp { return FoundBlock(block: head, probes: 0, isHead: true) }

        var probes = 0
        func fetch(_ number: Int) async throws -> BlockHeader {
            try Task.checkCancellation()
            probes += 1
            let header = try await source.block(number)
            guard header.number == number else {
                throw RPCFailure.malformed(host: "The server", reason: "it answered with block \(header.number) for \(number)")
            }
            return header
        }

        if target < anchors.first.timestamp {
            // Only genesis, with timestamp 0, is that old.
            return FoundBlock(block: try await fetch(0), probes: probes, isHead: false)
        }

        var low = anchors.first
        var high = ChainAnchor(number: head.number, timestamp: head.timestamp)
        var lowHeader: BlockHeader?
        let known = ([anchors.first, anchors.merge] + anchors.checkpoints)
            .filter { $0.number < head.number }
            .sorted { $0.number < $1.number }
        for point in known {
            if point.timestamp <= target {
                low = point
            } else {
                high = point
                break
            }
        }

        // Right after the Merge with nothing nearer known, slots give a better first guess.
        var firstGuess: Int?
        if low == anchors.merge {
            firstGuess = anchors.merge.number + (target - anchors.merge.timestamp) / anchors.slotSeconds
        }

        var halveNext = false
        while high.number - low.number > 1 {
            let span = high.number - low.number
            let guess: Int
            if let first = firstGuess {
                guess = first
                firstGuess = nil
            } else if halveNext || high.timestamp <= low.timestamp {
                guess = low.number + span / 2
            } else {
                guess = low.number + (target - low.timestamp) * span / (high.timestamp - low.timestamp)
            }
            let header = try await fetch(max(low.number + 1, min(high.number - 1, guess)))
            let point = ChainAnchor(number: header.number, timestamp: header.timestamp)
            if header.timestamp <= target {
                low = point
                lowHeader = header
            } else {
                high = point
            }
            onProbe(probes)
            halveNext = !halveNext && (high.number - low.number) * 2 > span
        }

        let block = if let lowHeader { lowHeader } else { try await fetch(low.number) }
        guard block.timestamp <= target else {
            // Only if a known point disagrees with the server.
            throw ETHPriceError("This server's blocks don't match Ethereum's history", hint: "Block \(block.number) has time \(block.timestamp), after \(target).")
        }
        return FoundBlock(block: block, probes: probes, isHead: false)
    }
}
