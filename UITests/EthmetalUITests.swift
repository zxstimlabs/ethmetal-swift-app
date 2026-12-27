import XCTest

/// Drives the iPhone and iPad build on the made-up network, so nothing here needs the internet.
final class EthmetalUITests: XCTestCase {
    private let address = "0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC"

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ arguments: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    @MainActor
    private func open(_ screen: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons[screen]
        if tab.waitForExistence(timeout: 2) { tab.tap() } else { app.staticTexts[screen].firstMatch.tap() }
    }

    @MainActor
    private func keep(_ name: String) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    /// A field that wraps is a text view to UIKit, and one that doesn't is a text field.
    @MainActor
    private func type(_ text: String, into identifier: String, in app: XCUIApplication) {
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND (elementType == %d OR elementType == %d)", identifier, XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(text)
    }

    @MainActor
    private func containing(_ text: String, in query: XCUIElementQuery) -> XCUIElement {
        query.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Adds, relaunches, edits, relaunches, removes, relaunches, with a real file underneath.
    @MainActor
    func testWalletsAreKept() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "Drives the iPhone's list; the iPad shares its storage")
        let storage = UUID().uuidString
        var app = launch("-test-storage", storage)
        app.buttons["Add a wallet"].tap()
        type(address, into: "address", in: app)
        type("Cold storage", into: "label", in: app)
        app.buttons["save"].tap()
        XCTAssertTrue(app.staticTexts["total"].waitForExistence(timeout: 5))
        keep("Added")

        app.terminate()
        app = launch("-test-storage", storage)
        open("Wallets", in: app)
        let row = containing("Cold storage", in: app.buttons)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains(address), "the whole address is shown")
        keep("Wallets")

        row.tap()
        app.buttons["wallet-menu"].tap()
        app.buttons["Edit…"].tap()
        type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "Renamed", into: "label", in: app)
        app.buttons["save"].tap()
        XCTAssertTrue(app.navigationBars["Renamed"].waitForExistence(timeout: 5))

        app.terminate()
        app = launch("-test-storage", storage)
        open("Wallets", in: app)
        let renamed = containing("Renamed", in: app.buttons)
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))
        renamed.tap()
        app.buttons["wallet-menu"].tap()
        app.buttons["Remove…"].tap()
        app.alerts.buttons["Remove"].tap()

        app.terminate()
        app = launch("-test-storage", storage)
        XCTAssertTrue(app.buttons["Add a wallet"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testNamesAreLookedUp() {
        let app = launch("-demo", "-screen", "add")
        type("demo.eth", into: "address", in: app)
        XCTAssertTrue(containing(address, in: app.staticTexts).waitForExistence(timeout: 20), "shows what the name points to")
        keep("Name")
        app.buttons["save"].tap()
        XCTAssertTrue(app.staticTexts["Total of 3 wallets"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testTheSameAddressIsRefused() {
        let app = launch("-demo", "-screen", "add")
        type("0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266", into: "address", in: app)
        app.buttons["save"].tap()
        XCTAssertTrue(containing("already follow this address", in: app.descendants(matching: .any)).waitForExistence(timeout: 5))
        keep("Duplicate")
    }

    @MainActor
    func testPortfolio() {
        let app = launch("-demo")
        let total = app.staticTexts["total"]
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label BEGINSWITH '$'"), evaluatedWith: total)
        waitForExpectations(timeout: 10)
        keep("Portfolio")
        app.buttons["asset-ETH"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Where it is"].waitForExistence(timeout: 5))
        keep("Asset")
    }

    @MainActor
    func testMissingDataIsSaid() {
        let partial = launch("-partial")
        XCTAssertTrue(containing("Base couldn't be read", in: partial.descendants(matching: .any)).waitForExistence(timeout: 15))
        XCTAssertTrue(partial.staticTexts["Incomplete"].firstMatch.exists)
        keep("One chain down")
        partial.terminate()

        let offline = launch("-offline")
        XCTAssertTrue(offline.staticTexts["Unknown"].firstMatch.waitForExistence(timeout: 15), "no total, rather than zero")
        XCTAssertFalse(offline.staticTexts["$0.00"].exists)
        keep("Offline")
    }

    @MainActor
    func testETHPrice() {
        let app = launch("-demo", "-screen", "eth")
        XCTAssertTrue(app.staticTexts["eth-price"].waitForExistence(timeout: 10))
        app.buttons["The Merge"].tap()
        XCTAssertTrue(containing("15 Sep 2022", in: app.staticTexts).waitForExistence(timeout: 15))
        keep("ETH price")
    }

    /// The app as it ships, on the real network. Only when asked for:
    /// `TEST_RUNNER_ETHMETAL_LIVE_TESTS=1 xcodebuild test …`
    @MainActor
    func testRealNetwork() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ETHMETAL_LIVE_TESTS"] == "1")
        let app = launch()
        for name in ["vitalik.eth", "jesse.base.eth"] {
            app.buttons["Add Wallet"].firstMatch.tap()
            type(name, into: "address", in: app)
            XCTAssertTrue(containing("0x", in: app.staticTexts).waitForExistence(timeout: 30), "\(name) resolves")
            app.buttons["save"].tap()
            XCTAssertTrue(app.staticTexts["total"].waitForExistence(timeout: 5))
        }
        expectation(for: NSPredicate(format: "exists == true"), evaluatedWith: containing("As of", in: app.staticTexts))
        waitForExpectations(timeout: 60)
        keep("Real portfolio")
        app.swipeUp()
        keep("Real portfolio, further down")
        open("ETH Price", in: app)
        XCTAssertTrue(app.staticTexts["eth-price"].waitForExistence(timeout: 30))
        app.buttons["The Merge"].tap()
        XCTAssertTrue(containing("15 Sep 2022", in: app.staticTexts).waitForExistence(timeout: 60))
        app.swipeUp()
        app.buttons["Prove it"].tap()
        XCTAssertTrue(containing("Proven", in: app.descendants(matching: .any)).waitForExistence(timeout: 60))
        keep("Real price, proven")
    }

    /// The iPad's layouts, to look at.
    @MainActor
    func testScreensOnIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        for (orientation, name) in [(UIDeviceOrientation.landscapeLeft, "landscape"), (.portrait, "portrait")] {
            XCUIDevice.shared.orientation = orientation
            for screen in ["portfolio", "wallet", "eth", "settings"] {
                let app = launch("-demo", "-screen", screen)
                sleep(4)
                keep("iPad \(name) \(screen)")
                app.terminate()
            }
        }
    }
}
