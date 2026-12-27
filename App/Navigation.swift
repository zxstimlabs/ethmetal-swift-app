import EthmetalKit
import SwiftUI

/// Which screen is open, shared by the tabs and the sidebar so that turning an iPad or resizing its
/// window keeps the place.
@Observable
final class Navigation {
    enum Screen: Hashable {
        case portfolio
        /// The list of wallets. Only the tabs have it: the sidebar lists them itself.
        case wallets
        case wallet(Wallet.ID)
        case ethPrice
        case settings
    }

    enum Route: Hashable {
        case wallet(Wallet.ID)
        /// An asset, in one wallet or in all of them.
        case asset(AssetLine.ID, wallet: Wallet.ID?)
    }

    private(set) var screen: Screen = .portfolio
    /// What's been opened on top of the screen.
    var path: [Route] = []

    var isAddingWallet = false
    var editing: Wallet?
    var removing: Wallet?

    func show(_ screen: Screen) {
        guard screen != self.screen else { return }
        path = []
        self.screen = screen
    }

    /// The tabs show a wallet on top of the list, the sidebar as a screen of its own.
    func adapt(toTabs isTabs: Bool) {
        if isTabs {
            guard case let .wallet(id) = screen else { return }
            path.insert(.wallet(id), at: 0)
            screen = .wallets
        } else if screen == .wallets {
            if case let .wallet(id) = path.first {
                path.removeFirst()
                screen = .wallet(id)
            } else {
                screen = .portfolio
            }
        }
    }
}
