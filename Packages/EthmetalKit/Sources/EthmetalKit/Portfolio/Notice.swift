import Foundation

/// What a total is missing, in words. Gaps with the same cause are told once.
public struct Notice: Hashable, Sendable, Identifiable {
    public let title: String
    public let detail: String

    public var id: Self { self }
}

extension PortfolioSummary {
    /// The gaps as text. `names` are the wallets' labels.
    public func notices(names: [Wallet.ID: String]) -> [Notice] {
        chainNotices(names) + priceNotices + unreadableNotices(names)
    }

    private struct Cause: Hashable {
        let message: String
        /// When the balances shown instead are from, as it's written.
        let since: String?
    }

    /// Being offline breaks every chain alike, so wallets and chains with one cause share a notice.
    private func chainNotices(_ names: [Wallet.ID: String]) -> [Notice] {
        var failures: [(chain: ChainID, cause: Cause, wallets: [String])] = []
        for case let .chain(chain, wallet, message, since) in gaps {
            let cause = Cause(message: message, since: since.map { Moment.text($0) })
            let name = names[wallet] ?? "a wallet"
            if let index = failures.firstIndex(where: { $0.chain == chain && $0.cause == cause }) {
                failures[index].wallets.append(name)
            } else {
                failures.append((chain, cause, [name]))
            }
        }
        var merged: [(chains: [String], cause: Cause, wallets: [String])] = []
        for (chain, cause, wallets) in failures {
            let chain = Chain.with(chain)?.name ?? chain.rawValue
            if let index = merged.firstIndex(where: { $0.cause == cause && $0.wallets == wallets }) {
                merged[index].chains.append(chain)
            } else {
                merged.append(([chain], cause, wallets))
            }
        }
        return merged.map { chains, cause, wallets in
            let chains = Self.list(chains)
            if let since = cause.since {
                return Notice(title: "\(chains) couldn't be updated", detail: "Balances of \(Self.list(wallets)) there are from \(since). \(cause.message)")
            }
            return Notice(title: "\(chains) couldn't be read", detail: "What \(Self.list(wallets)) \(wallets.count == 1 ? "holds" : "hold") there isn't in the total. \(cause.message)")
        }
    }

    private var priceNotices: [Notice] {
        var symbols: [(state: PriceState, symbols: [String])] = []
        for case let .unpriced(asset, state) in gaps {
            if let index = symbols.firstIndex(where: { $0.state == state }) {
                // Ether is on every chain, but it's one price that's missing.
                if !symbols[index].symbols.contains(asset.symbol) { symbols[index].symbols.append(asset.symbol) }
            } else {
                symbols.append((state, [asset.symbol]))
            }
        }
        return symbols.map { state, symbols in
            let isOne = symbols.count == 1
            let left = "\(isOne ? "It isn't" : "They aren't") in the total."
            switch state {
            case let .failed(message): return Notice(title: "Couldn't load the price of \(Self.list(symbols))", detail: "\(left) \(message)")
            case .off: return Notice(title: "Token prices are off", detail: "\(Self.list(symbols)) \(isOne ? "isn't" : "aren't") in the total. You can turn token prices on in Settings.")
            default: return Notice(title: "No reliable price for \(Self.list(symbols))", detail: left)
            }
        }
    }

    private func unreadableNotices(_ names: [Wallet.ID: String]) -> [Notice] {
        var tokens: [(assets: [Asset], names: [String])] = []
        for case let .unreadable(assets, wallet) in gaps {
            let name = names[wallet] ?? "a wallet"
            if let index = tokens.firstIndex(where: { $0.assets == assets }) {
                tokens[index].names.append(name)
            } else {
                tokens.append((assets, [name]))
            }
        }
        return tokens.map { assets, names in
            let chain = assets.first.flatMap { Chain.with($0.id.chain)?.name } ?? "a chain"
            return Notice(
                title: "\(Self.list(assets.map(\.symbol))) on \(chain) didn't answer",
                detail: "If \(Self.list(names)) \(names.count == 1 ? "holds" : "hold") any, it's missing here."
            )
        }
    }

    /// "A", "A and B", "A, B and C", or "A, B, C and 4 more".
    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        case 2 ... 4: items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        default: items.prefix(3).joined(separator: ", ") + " and \(items.count - 3) more"
        }
    }
}

/// Dates and times as the app writes them.
public enum Moment {
    /// "27 Dec 2026, 14:05", in the device's time zone unless told otherwise.
    public static func text(_ date: Date, seconds: Bool = false, in zone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = seconds ? "d MMM yyyy, HH:mm:ss" : "d MMM yyyy, HH:mm"
        return formatter.string(from: date)
    }

    public static let utc = TimeZone(identifier: "UTC")!
}
