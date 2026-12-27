# ETHmetal

A portfolio tracker for iPhone, iPad and Mac. Add wallet addresses and see what they hold and what it's worth. It's the native counterpart of the `ethmetal-web-app`, whose ETH price tool is in it too.

It only looks. There are no private keys, no secret phrases and no signing, so it can't move anything.

- **Wallets:** any number of addresses, by address or ENS name, each with a label. They're saved on the device.
- **Balances:** ETH and 166 large tokens on Ethereum, Arbitrum and Base, plus any token you add by its contract. Per wallet and all together, with US dollar values and a total.
- **Honest totals:** when a chain or a price can't be loaded, the app says which one, why, and that the total is incomplete. A missing number never becomes a zero.
- **ETH price:** at any moment since January 2019, read from Uniswap's pools on Ethereum, with a Merkle proof on demand and a chart.

[docs/roadmap.md](docs/roadmap.md) has what's planned next.

## Requirements

- iOS 18 or macOS 15.
- Xcode 26 or later. It's built with Xcode 27.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Setup

```sh
brew install xcodegen   # once
xcodegen generate       # makes Ethmetal.xcodeproj from project.yml
open Ethmetal.xcodeproj
```

The `.xcodeproj` isn't committed. Edit `project.yml`, and run `xcodegen generate` again after adding or removing files.

> [!IMPORTANT]
> The bundle ID is `com.ethmetal`. Running on a real device, or on the Mac from Xcode, needs the team's Apple developer account, and the first time makes Xcode register the ID there. Simulators need no account, and neither does this Mac build:

```sh
xcodebuild build -project Ethmetal.xcodeproj -scheme Ethmetal -destination 'platform=macOS' \
  -derivedDataPath build/mac CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
open build/mac/Build/Products/Debug/ETHmetal.app
```

## Tests

```sh
cd Packages/EthmetalKit
swift test                                          # the logic; needs no network
ETHMETAL_LIVE_TESTS=1 swift test --filter Live      # against the real chains
```

The live tests compare a public address's Ethereum balances with a block explorer (Routescan), and its Arbitrum and Base balances with another operator's node.

UI tests drive the iPhone and iPad builds on a made-up network and keep screenshots:

```sh
xcodebuild test -project Ethmetal.xcodeproj -scheme Ethmetal -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/ios
TEST_RUNNER_ETHMETAL_LIVE_TESTS=1 xcodebuild test …  # adds one that uses the real network
```

`tools/mac-screenshot.sh` takes pictures of the Mac app's windows.

### Launch arguments

Debug builds take these:

| Argument | What it does |
|---|---|
| `-demo` | Made-up wallets on a made-up network. |
| `-empty` | The same network without wallets. |
| `-partial`, `-offline` | One chain is down, or everything is. |
| `-screen <name>` | Opens `wallets`, `wallet`, `asset`, `eth`, `settings`, `add` or `edit`. |
| `-test-storage <name>` | The made-up network with real files, for checking that things are kept. |

On the Mac, give the ones without a value one: `-demo YES -screen eth`. AppKit reads arguments in pairs, and no window opens otherwise.

## Layout

- `project.yml`: one app target for iPhone, iPad and Mac, and its UI tests.
- `App/`: the SwiftUI app. Tabs on an iPhone and in a narrow iPad window, a sidebar on the iPad and the Mac.
- `Packages/EthmetalKit/`: everything that isn't UI, with tests.
  - `RPC/`: JSON-RPC with batching, fallback servers and errors in plain words.
  - `Portfolio/`: reading balances, token prices, and adding it all up.
  - `ETHPrice/`: the price engine: finding the block, choosing the pool, reading it, proving it.
  - `ENS/`, `Assets/`, `Chains/`, `Primitives/`: names, tokens, chains, and exact numbers.
  - `Stores/`: what the app keeps and shows.
  - `Demo/`: the made-up network. Debug builds only.
- `UITests/`, `tools/`, `docs/`.

## Where the numbers come from

| What | From | Who learns what |
|---|---|---|
| Balances | `rpc.zxstim.com`, then public servers if it can't answer | The server that answers sees your addresses, together, and your IP address. |
| ETH's price | Uniswap's pools on Ethereum, over the same servers | Nothing about you but your IP address. |
| Token prices | [DefiLlama](https://defillama.com) | Which tokens you hold and your IP address, but not your addresses or amounts. |
| ENS names | The ENS contracts, over the same servers. Some names, such as `name.base.eth`, are answered by a gateway their owner chose. | The gateway sees the name and your IP address. |

In Settings you can use your own server for a chain, turn the public ones off, and turn token prices off.

Tokens come from a list in the app, since a node can't say which tokens an address holds. The app checks each listed token's balance. A token that isn't on the list isn't shown until you add its contract.

Every listed token had a price on DefiLlama when the list was made. A price it's unsure of, or one older than a day, isn't used.

### Changing the token list

The list is short on purpose and kept by hand, in `Packages/EthmetalKit/Sources/EthmetalKit/Resources/token-list.json`. A token belongs on it when all of it on a chain is worth at least $100 million on Ethereum, or $10 million on Arbitrum or Base. The same asset on another chain joins it from $1 million. Tokens with the same `group` are added up as one asset.

After a change, check every token against its chain:

```sh
python3 -I tools/check-token-list.py
```

## Storage

`portfolio.json` (wallets and added tokens) and `settings.json` (chains, servers, switches) in the app's Application Support folder. iOS keeps them encrypted while the device is locked. A file that can't be read is set aside, never overwritten. Balances and prices aren't saved.

A server's URL often holds a key. It's kept in `settings.json`, and only its host is ever shown.

## What it's built on

- [BigInt](https://github.com/attaswift/BigInt) for exact amounts, [CryptoSwift](https://github.com/krzyzanowskim/CryptoSwift) for Keccak-256, [ENSNormalize](https://github.com/adraffy/ENSNormalize.swift) for ENS names. BigInt and ENSNormalize are MIT. See Settings → About → Open source licenses for the notices.
- CryptoSwift — This product includes software developed by the "Marcin Krzyzanowski" (http://krzyzanowskim.com/).
- The price engine's method, its presets and its test proofs come from `ethmetal-web-app`.
- The token list started from the UnitMetal Token List, which is based on Uniswap Labs Default.
- JetBrains Mono, under the SIL Open Font License (`App/Fonts/OFL.txt`).

## License

[MIT](LICENSE). The font and the packages above keep their own.
