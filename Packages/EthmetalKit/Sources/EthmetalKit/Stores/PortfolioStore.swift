import Foundation
import Observation

/// The addresses and tokens the user added, saved as they change.
@MainActor
@Observable
public final class PortfolioStore {
    public private(set) var sources: [PortfolioSource] = []
    /// Tokens added by their address, besides the bundled list.
    public private(set) var customTokens: [Asset] = []
    /// Why the saved file couldn't be read, or the last change couldn't be saved.
    public private(set) var problem: String?

    @ObservationIgnored private let storage: any DataStorage
    /// The saved file is there but can't be read, so it's set aside before anything is written.
    @ObservationIgnored private var hasUnreadableFile = false
    private static let key = "portfolio"

    private struct File: Codable {
        static let currentVersion = 1
        var version = currentVersion
        var sources: [PortfolioSource]
        var customTokens: [Asset]
    }

    public init(storage: any DataStorage) {
        self.storage = storage
        load()
    }

    public var wallets: [Wallet] {
        sources.compactMap { if case let .wallet(wallet) = $0 { wallet } else { nil } }
    }

    public func wallet(_ id: Wallet.ID) -> Wallet? {
        wallets.first { $0.id == id }
    }

    public func wallet(at address: Address) -> Wallet? {
        wallets.first { $0.address == address }
    }

    public enum Refusal: LocalizedError, Hashable, Sendable {
        case duplicate(label: String)
        case duplicateToken(symbol: String)
        case notSaved(String)

        public var errorDescription: String? {
            switch self {
            case let .duplicate(label): "You already follow this address, as “\(label)”."
            case let .duplicateToken(symbol): "\(symbol) is already checked on this chain."
            case let .notSaved(reason): "That couldn't be saved: \(reason)"
            }
        }
    }

    public func add(_ wallet: Wallet) throws(Refusal) {
        if let existing = self.wallet(at: wallet.address) { throw .duplicate(label: existing.label) }
        try change { $0.sources.append(.wallet(wallet)) }
    }

    public func update(_ wallet: Wallet) throws(Refusal) {
        if let existing = self.wallet(at: wallet.address), existing.id != wallet.id { throw .duplicate(label: existing.label) }
        try change { file in
            guard let index = file.sources.firstIndex(where: { Self.isWallet($0, wallet.id) }) else { return }
            file.sources[index] = .wallet(wallet)
        }
    }

    public func removeWallet(_ id: Wallet.ID) throws(Refusal) {
        try change { $0.sources.removeAll { Self.isWallet($0, id) } }
    }

    public func moveWallets(from offsets: IndexSet, to destination: Int) throws(Refusal) {
        // Offsets count wallets only, so anything unknown stays at the end.
        var moved = wallets
        let picked = offsets.map { moved[$0] }
        let target = destination - offsets.count { $0 < destination }
        for index in offsets.reversed() { moved.remove(at: index) }
        moved.insert(contentsOf: picked, at: target)
        try change { file in
            file.sources = moved.map(PortfolioSource.wallet) + file.sources.filter { if case .unknown = $0 { true } else { false } }
        }
    }

    public func addToken(_ token: Asset) throws(Refusal) {
        let known = TokenList.bundled.tokens(on: token.id.chain) + customTokens
        if let existing = known.first(where: { $0.id == token.id }) { throw .duplicateToken(symbol: existing.symbol) }
        try change { $0.customTokens.append(token) }
    }

    public func removeToken(_ id: AssetID) throws(Refusal) {
        try change { $0.customTokens.removeAll { $0.id == id } }
    }

    private static func isWallet(_ source: PortfolioSource, _ id: Wallet.ID) -> Bool {
        if case let .wallet(wallet) = source { wallet.id == id } else { false }
    }

    // MARK: - Saving

    private func load() {
        do {
            guard let data = try storage.load(Self.key) else { return }
            let file = try JSONDecoder().decode(File.self, from: data)
            guard file.version <= File.currentVersion else {
                hasUnreadableFile = true
                problem = "Your wallets were saved by a newer version of ETHmetal. Update the app to see them. If you add one here first, the old file is kept next to the new one."
                return
            }
            sources = file.sources
            customTokens = file.customTokens
        } catch {
            hasUnreadableFile = true
            problem = "Your saved wallets couldn't be read. If you add one now, the old file is kept next to the new one. (\(error.localizedDescription))"
        }
    }

    /// Saves first and only then shows the change, so what's on screen is what's on disk.
    private func change(_ edit: (inout File) -> Void) throws(Refusal) {
        var file = File(sources: sources, customTokens: customTokens)
        edit(&file)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
            let data = try encoder.encode(file)
            if hasUnreadableFile {
                try storage.setAside(Self.key)
                hasUnreadableFile = false
            }
            try storage.save(data, for: Self.key)
        } catch {
            throw .notSaved(error.localizedDescription)
        }
        sources = file.sources
        customTokens = file.customTokens
        problem = nil
    }
}
