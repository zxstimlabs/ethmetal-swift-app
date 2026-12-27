import EthmetalKit
import SwiftUI

/// What the app starts with: the real thing, or in debug builds what the launch arguments ask for.
///
/// - `-demo`: made-up wallets on a made-up network. `-empty`: that network and no wallets.
/// - `-partial`: one chain is down. `-offline`: everything is.
/// - `-test-storage <name>`: the made-up network with a real file, for checking that things are kept.
/// - `-screen <name>`: `wallets`, `wallet`, `asset`, `eth`, `settings`, `add` or `edit`.
///
/// On the Mac, give the ones without a value one, as in `-demo YES -screen eth`. AppKit reads arguments
/// in pairs and takes a leftover for a file to open, and then no window appears.
enum Launch {
    static func model() -> AppModel {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let down: Set<ChainID> = arguments.contains("-offline") ? Set(Chain.all.map(\.id)) : arguments.contains("-partial") ? [Chain.base.id] : []
        if let name = value(after: "-test-storage") {
            let directory = URL.applicationSupportDirectory.appending(path: "ETHmetal-test-\(name)", directoryHint: .isDirectory)
            return AppModel(storage: FileStorage(directory: directory)) { DemoNetwork.connections(settings: $0, down: down) }
        }
        if !arguments.filter({ ["-demo", "-empty", "-partial", "-offline"].contains($0) }).isEmpty {
            let storage = arguments.contains("-empty") ? DemoNetwork.storage(wallets: []) : DemoNetwork.storage()
            return AppModel(storage: storage) { DemoNetwork.connections(settings: $0, down: down) }
        }
        #endif
        return AppModel(storage: FileStorage.applicationSupport)
    }

    static func navigation(for model: AppModel) -> Navigation {
        let navigation = Navigation()
        #if DEBUG
        switch value(after: "-screen") {
        case "wallets": navigation.show(.wallets)
        case "wallet": if let wallet = model.store.wallets.first { navigation.show(.wallet(wallet.id)) }
        case "asset": navigation.path = [.asset("ether", wallet: nil)]
        case "eth": navigation.show(.ethPrice)
        case "settings": navigation.show(.settings)
        case "add": navigation.isAddingWallet = true
        case "edit": navigation.editing = model.store.wallets.first
        default: break
        }
        #endif
        return navigation
    }

    #if DEBUG
    static func value(after name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
    #endif
}
