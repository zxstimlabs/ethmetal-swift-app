import BigInt
import Foundation

/// The values behind a price, proven from the block's state root down, next to what was reported.
public struct PriceProof: Hashable, Sendable {
    public struct Check: Hashable, Sendable, Identifiable {
        public let label: String
        public let proven: BigUInt
        public let reported: BigUInt
        public var isMatch: Bool { proven == reported }
        public var id: String { label }
    }

    public let checks: [Check]
    /// Every value reported is the one proven.
    public var isValid: Bool { checks.allSatisfy(\.isMatch) }
}

/// A proof that doesn't add up: a hash that doesn't match, or a node that makes no sense.
public struct ProofFailure: LocalizedError, Hashable, Sendable {
    public let reason: String
    public var errorDescription: String? { "The proof doesn't hold: \(reason)." }
}

/// Merkle-Patricia proofs, as `eth_getProof` returns them. Every step has to hash to what the step
/// before it says, up to the state root. The block header itself is taken from the server.
enum StateProof {
    struct Account: Hashable, Sendable {
        let nonce: BigUInt
        let balance: BigUInt
        let storageRoot: Data
        let codeHash: Data
    }

    /// Follows `key` down from `root`. Returns the value there, or nil if the proof shows there's
    /// none.
    static func value(at key: Data, root: Data, proof: [Data]) throws(ProofFailure) -> Data? {
        let path = nibbles(keccak256(key))
        var position = 0
        var next = 0
        var reference = RLP.bytes(root)
        while true {
            let node: RLP
            switch reference {
            case let .bytes(hash):
                if hash.isEmpty { return nil }
                guard next < proof.count else { throw ProofFailure(reason: "it ends early") }
                guard keccak256(proof[next]) == hash else { throw ProofFailure(reason: "node \(next) doesn't hash to what its parent says") }
                do { node = try RLP.decode(proof[next]) } catch { throw ProofFailure(reason: error.reason) }
                next += 1
            case .list:
                // A node under 32 bytes sits inside its parent.
                node = reference
            }
            guard case let .list(items) = node else { throw ProofFailure(reason: "a node isn't a list") }
            switch items.count {
            case 17:
                guard position < path.count else { throw ProofFailure(reason: "the key ran out at a branch") }
                reference = items[Int(path[position])]
                position += 1
            case 2:
                guard case let .bytes(encoded) = items[0] else { throw ProofFailure(reason: "a path isn't bytes") }
                let all = nibbles(encoded)
                guard let flag = all.first, flag <= 3 else { throw ProofFailure(reason: "a path has a bad prefix") }
                let part = all.dropFirst(flag & 1 == 1 ? 1 : 2)
                let matches = path.dropFirst(position).starts(with: part)
                if flag >= 2 {
                    guard matches, position + part.count == path.count else { return nil }
                    guard case let .bytes(value) = items[1] else { throw ProofFailure(reason: "a leaf isn't bytes") }
                    return value
                }
                guard matches else { return nil }
                position += part.count
                reference = items[1]
            default:
                throw ProofFailure(reason: "a node has \(items.count) items")
            }
        }
    }

    static func account(_ address: Address, stateRoot: Data, proof: [Data]) throws(ProofFailure) -> Account {
        guard let value = try value(at: address.bytes, root: stateRoot, proof: proof) else {
            throw ProofFailure(reason: "\(address) has no account")
        }
        let decoded: RLP
        do { decoded = try RLP.decode(value) } catch { throw ProofFailure(reason: error.reason) }
        guard case let .list(items) = decoded, items.count == 4 else { throw ProofFailure(reason: "an account has the wrong fields") }
        let fields = items.compactMap { if case let .bytes(data) = $0 { data } else { nil } }
        guard fields.count == 4 else { throw ProofFailure(reason: "an account has the wrong fields") }
        return Account(nonce: BigUInt(fields[0]), balance: BigUInt(fields[1]), storageRoot: fields[2], codeHash: fields[3])
    }

    static func storage(slot: Data, root: Data, proof: [Data]) throws(ProofFailure) -> BigUInt {
        // A slot that isn't there holds zero.
        guard let value = try value(at: slot, root: root, proof: proof) else { return 0 }
        do {
            guard case let .bytes(data) = try RLP.decode(value) else { throw ProofFailure(reason: "a stored value isn't bytes") }
            return BigUInt(data)
        } catch let failure as RLP.Failure {
            throw ProofFailure(reason: failure.reason)
        } catch {
            throw ProofFailure(reason: "a stored value can't be read")
        }
    }

    private static func nibbles(_ data: Data) -> [UInt8] {
        data.flatMap { [$0 >> 4, $0 & 15] }
    }
}

struct PriceProver: Sendable {
    let rpc: any RPCCaller

    private static func mask(_ bits: Int) -> BigUInt { (BigUInt(1) << bits) - 1 }

    func prove(_ reading: PoolReading, of pool: Pool, in block: BlockHeader, origin: PriceOrigin) async throws -> PriceProof {
        switch reading {
        case let .v3(sqrtPriceX96, _, liquidity):
            let proven = try await prove(pool.address, slots: [Mainnet.Slot.v3Slot0.word, Mainnet.Slot.v3Liquidity.word], in: block)
            var checks = [PriceProof.Check(label: "sqrtPriceX96 (slot 0)", proven: proven.values[0] & Self.mask(160), reported: sqrtPriceX96)]
            // Adding or removing liquidity emits no Swap, so an event's liquidity can be out of date.
            if origin == .state {
                checks.append(.init(label: "liquidity (slot 4)", proven: proven.values[1], reported: liquidity))
            }
            return PriceProof(checks: checks)
        case let .v2(usdc, weth):
            let proven = try await prove(pool.address, slots: [Mainnet.Slot.v2Reserves.word], in: block)
            return PriceProof(checks: [
                .init(label: "USDC reserve (slot 8)", proven: proven.values[0] & Self.mask(112), reported: usdc),
                .init(label: "WETH reserve (slot 8)", proven: (proven.values[0] >> 112) & Self.mask(112), reported: weth),
            ])
        case let .v1(usdc, ether):
            // keccak256(holder ++ slot): where a Solidity mapping keeps that holder's value.
            let balanceSlot = keccak256(pool.address.bytes.leftPadded(to: 32) + Mainnet.Slot.usdcBalances.word)
            async let exchange = prove(pool.address, slots: [], in: block)
            async let token = prove(Mainnet.usdc, slots: [balanceSlot], in: block)
            return try await PriceProof(checks: [
                .init(label: "ETH reserve (balance)", proven: exchange.account.balance, reported: ether),
                .init(label: "USDC reserve (slot 9)", proven: token.values[0] & Self.mask(255), reported: usdc),
            ])
        }
    }

    private func prove(_ address: Address, slots: [Data], in block: BlockHeader) async throws -> (account: StateProof.Account, values: [BigUInt]) {
        let response = try await rpc.send(RPCRequest("eth_getProof", [
            .string(address.lowercased),
            .array(slots.map { .string($0.hex) }),
            BlockRef.number(block.number).tag,
        ]), needs: .proofs)
        let account = try StateProof.account(address, stateRoot: block.stateRoot, proof: Self.nodes(response["accountProof"]))
        let storage = response["storageProof"]?.array ?? []
        let values = try slots.map { slot in
            // Servers write the key padded or not.
            guard let entry = storage.first(where: { $0["key"]?.string.flatMap { Data(hexString: $0) }?.leftPadded(to: 32) == slot }) else {
                throw ProofFailure(reason: "the server left out a slot")
            }
            return try StateProof.storage(slot: slot, root: account.storageRoot, proof: Self.nodes(entry["proof"]))
        }
        return (account, values)
    }

    private static func nodes(_ value: JSONValue?) throws(ProofFailure) -> [Data] {
        let nodes = value?.array?.compactMap { $0.string.flatMap { Data(hexString: $0) } }
        guard let nodes, nodes.count == value?.array?.count else { throw ProofFailure(reason: "it isn't a list of nodes") }
        return nodes
    }
}
