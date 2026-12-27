# ETHmetal

View-only portfolio tracker for iPhone, iPad and Mac in SwiftUI, the counterpart of `ethmetal-web-app`. README.md has setup, tests and layout; docs/roadmap.md has what comes next.

## Rules
- View-only: no private keys, secret phrases or signing. Adding any is the user's decision.
- rotki is AGPL-3.0. Learn from what it does, but never copy or translate its code, data files or artwork.
- The user agreed to the bundle ID `com.ethmetal` on 27 December 2026. Automatic signing for a device or the Mac registers it. Ask before registering anything else with Apple, and before any TestFlight upload.
- Never commit API keys, private RPC URLs or anyone's own addresses. Use public or well-known test addresses in tests, previews and screenshots.
- Nothing past phase 1 of the roadmap without the user's yes.

## Conventions
- XcodeGen makes the project from `project.yml`; it isn't committed. Run `xcodegen generate` after adding or removing files.
- UI lives in `App/`. Everything else lives in `Packages/EthmetalKit`, with tests that need no network (`swift test`).
- One target builds for iPhone, iPad and native macOS. Build both after UI changes. Layouts follow the width they get, not the platform.
- Swift 6, iOS 18 and macOS 15. The app target defaults to the main actor; EthmetalKit doesn't, and marks its heavy entry points `@concurrent`. It also turns on member import visibility, so each file imports what it uses.
- **Amounts are exact.** `BigUInt` in the smallest unit, `USD` and `Price` for money. Floating point is only for drawing charts and shares.
- **A missing number is never zero.** What couldn't be read or priced becomes a `Gap`, is named in a `Notice` and stays out of the total. A total that can't be known is nil.
- Errors name a server's host, never its URL, which may hold a key.
- Check that a server is on the right chain before using its answers (`RPCClient` does).
- The token list is short on purpose. README.md has the rule for what's on it; run `tools/check-token-list.py` after changing it.
- Chains and assets have CAIP-2 and CAIP-19 names (`ChainID`, `AssetID`). A new kind of source is a new case of `PortfolioSource` with its own `kind`; unknown kinds must survive being loaded and saved.
- Saved files are versioned and never overwritten when they can't be read. Give a new setting a default for older files.
- `Data(hexString:)` is ours. CryptoSwift's `Data(hex:)` accepts garbage, so keep that import internal and don't use it.
- Style: JetBrains Mono (`Font.mono`), black and white, red only for what went wrong. Whole addresses, never cut (`AddressText`). Two columns go through `TwoSides`, which stacks them at the largest text sizes.
- Numbers and dates are written one way everywhere (`Units`, `Moment`), in English.

## Checking
- `xcodebuild test` needs its own simulator and `-derivedDataPath build/ios`; other sessions on this Mac use simulators too. Name the OS (`name=…,OS=18.6`) for one that isn't on the latest.
- UI tests keep screenshots: `xcrun xcresulttool export attachments --path <xcresult> --output-path <folder>`. Look at them.
- For the Mac, `tools/mac-screenshot.sh` with `-demo YES`.
- Blockscout, Arbiscan and Basescan turn scripts away with a bot check. Leave it be.
