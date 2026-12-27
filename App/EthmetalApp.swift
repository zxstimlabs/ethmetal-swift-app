import EthmetalKit
import SwiftUI

@main
struct EthmetalApp: App {
    @State private var model: AppModel
    @State private var navigation: Navigation

    init() {
        Theme.registerFonts()
        Theme.configureAppearance()
        let model = Launch.model()
        let navigation = Launch.navigation(for: model)
        _model = State(initialValue: model)
        _navigation = State(initialValue: navigation)
    }

    var body: some Scene {
        #if os(macOS)
        // One window: a second would only show the same portfolio.
        Window("ETHmetal", id: "main") {
            RootView()
                .environment(model)
                .environment(navigation)
                .frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 1180, height: 800)
        .commands { AppCommands(model: model, navigation: navigation) }

        Settings {
            SettingsView()
                .environment(model)
                .font(.mono())
                .frame(width: 560, height: 640)
        }
        #else
        WindowGroup {
            RootView()
                .environment(model)
                .environment(navigation)
        }
        .commands { AppCommands(model: model, navigation: navigation) }
        #endif
    }
}

/// Menu commands, and shortcuts for a keyboard on the iPad.
struct AppCommands: Commands {
    let model: AppModel
    let navigation: Navigation

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Wallet…") { navigation.isAddingWallet = true }
                .keyboardShortcut("n")
        }
        CommandGroup(before: .sidebar) {
            Button("Refresh") { Task { await model.portfolio.refresh() } }
                .keyboardShortcut("r")
            Divider()
            Button("Portfolio") { navigation.show(.portfolio) }
                .keyboardShortcut("1")
            Button("ETH Price") { navigation.show(.ethPrice) }
                .keyboardShortcut("2")
            Divider()
        }
    }
}
