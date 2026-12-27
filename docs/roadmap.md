# Roadmap: from version 1 to rotki's features

[rotki](https://rotki.com) is an open source portfolio tracker, accounting tool and tax reporter for the desktop. The goal is to get to what it does, as an app for iPhone, iPad and Mac. This page lists its features in the order it makes sense to build them, what each phase needs, and what an iPhone can't reasonably do.

rotki's features were read from its public documentation on 27 December 2026, when v1.44.3 was the latest version ([sources](#sources)). rotki's code is AGPL-3.0, so this app only takes ideas from it: no code, data files or artwork.

Phase 1 is built. **Everything after it waits for a yes.**

## At a glance

| Phase | What you get | New keys or accounts | Storage |
|---|---|---|---|
| **1. Wallets now** (built) | Balances and value of any address on Ethereum, Arbitrum and Base; ETH's price since 2019 | None | JSON files |
| **2. All of a wallet** | More EVM chains, every token found by itself, manual balances, tags | Optional indexer key | JSON files |
| **3. Value over time** | Net worth graph, other currencies, widgets, sync between your devices | None | SQLite, iCloud |
| **4. Beyond Ethereum** | Bitcoin, Solana and others; exchange accounts; staked ETH | Read-only exchange keys | Keychain for keys |
| **5. DeFi and NFTs** | Lending, liquidity and staking positions, debts, NFTs | Optional NFT key | SQLite |
| **6. History** | Every transaction, decoded into plain events | Indexer key, for most chains | SQLite, large |
| **7. Cost basis and tax** | Gains and losses, reports, CSV export | None | SQLite |
| **8. The rest** | Reminders, airdrops, address book, assistant access on the Mac | Varies | SQLite |

The order follows what depends on what. Tax needs history, history needs a database and an indexer, and a graph is worth more the earlier it starts recording. That's a reason to do phase 3's daily snapshot soon, even before the rest of phase 2.

## Decisions that shape everything after version 1

1. **An indexer, or not.** An Ethereum node can't answer "which tokens does this address hold?" or "what did it do?". Version 1 asks about a list of 166 large tokens instead. Phases 2 and 6 are much better with an indexer (Etherscan, Blockscout, Alchemy…), which needs a key and sees your addresses. *Recommended:* optional, off by default, with your own key.
2. **Whether anything runs on a server.** rotki keeps everything on your computer, and so does this app. A small server of ZxStim's could do what a phone can't: record values every day and prepare history. It would also hold people's addresses. *Recommended:* no server. Let the Mac do the heavy work and sync the result.
3. **Sync.** rotki sells encrypted sync between devices. iCloud's private database does that without a server of our own. *Recommended:* iCloud, optional, from phase 3.
4. **View-only, or sending too.** rotki can now send ETH and tokens through a connected wallet. This app can't sign anything, on purpose, and ETHnym already is the wallet. *Recommended:* stay view-only.

## Phase 1: wallets now (built)

- Any number of addresses, by address or ENS name, each with a label. Edit, reorder, remove.
- ETH and 166 listed tokens on Ethereum, Arbitrum and Base, plus any token added by its contract.
- One portfolio and one screen per wallet: amounts, US dollar values, total, shares by wallet and by chain. What couldn't be read or priced is named and left out of the total. (rotki counts an asset without a current price as zero.)
- ETH's price at any moment since January 2019, from Uniswap's own pools, with a Merkle proof on demand and a chart.
- Your own server for each chain.

**Data:** JSON-RPC through rpc.zxstim.com with public servers as a fallback; DefiLlama for token prices.

## Phase 2: all of a wallet

- **More EVM chains.** rotki covers Optimism, Polygon, Gnosis, Scroll, BNB Chain, Avalanche, HyperEVM and Monad besides our three. Each needs a server, an explorer link, tokens for the list and a price for its own currency, which isn't always ether.
- **Finding tokens by itself,** with an indexer or a longer list. rotki checks its whole asset database in batches, as this app checks its list.
- **Hiding tokens:** ignore one, and hide likely spam. This has to come with automatic discovery, since anyone can send any address a token called "Claim $5,000".
- **Manual balances** for cash, a hardware wallet elsewhere, shares or property, with an amount and a price of your own.
- **Tags and groups,** filters, and adding many addresses at once or from a CSV file.
- **More price sources** in an order you choose, and a price you set yourself for what has none. rotki uses CoinGecko, DefiLlama, CryptoCompare, Alchemy, Moralis, Uniswap and Kraken.

| Needs | |
|---|---|
| Data | A server for each chain. An indexer for tokens. |
| Keys | Indexer: your own, optional. rotki's documentation says Etherscan needs none for Ethereum, a free key for Arbitrum and Polygon, and a paid one for Base and BNB Chain. CoinGecko: a key for more than light use. |
| Storage | Today's files. |

## Phase 3: value over time

- **A snapshot a day,** and a graph of the total, of one asset, and of one wallet. rotki records one at login and every 24 hours.
- **Filling in the past.** Our own gateway serves old state, so balances at past blocks can be read for wallets that are added late. It only covers tokens the app knows.
- **Other currencies,** from the European Central Bank's daily rates.
- **Widgets,** and a notification when the total or a price moves by an amount you choose.
- **iCloud sync** and an encrypted backup file.

| Needs | |
|---|---|
| Data | DefiLlama's past prices, and the ETH price engine that's already here. |
| Keys | None. An iCloud container on the Apple developer account. |
| Storage | SQLite instead of JSON for snapshots. Amounts stay exact, stored as text. |

**The catch:** iOS decides when an app may work in the background, and may not let it for days. Saved files are also locked while the phone is. So a snapshot can't be promised every day from a phone alone: gaps get filled from old state where possible and are shown as gaps where not. A Mac that's on does better.

## Phase 4: beyond Ethereum

- **Bitcoin** by address or extended public key (xpub, ypub, zpub), whose addresses are worked out on the device. Then **Bitcoin Cash, Solana, Polkadot and Kusama,** as rotki has.
- **Exchange accounts** with read-only API keys. rotki has more than 20: Kraken, Coinbase, Binance, Bitstamp, Bitfinex, Gemini, KuCoin, OKX, Bybit and others. *Recommended:* only the ones you use, one at a time.
- **Staked ETH:** validators by index, public key or deposit address, with rewards.

| Needs | |
|---|---|
| Data | Bitcoin: an Esplora server (blockstream.info, mempool.space or your own). Solana: an RPC server. Validators: a beacon node, or beaconcha.in. |
| Keys | One read-only key for each exchange account. Possibly one for beaconcha.in. |
| Storage | Exchange keys in the Keychain, this device only. Custom servers move there too, since their URLs may hold a key. |

**The catch:** a server asked about an xpub's addresses can tell they belong together. Exchanges that tie a key to one IP address don't work from a phone, whose address changes. And the app has to refuse a key that can trade or withdraw, wherever the exchange's API says what a key can do.

## Phase 5: DeFi and NFTs

- **Positions:** deposits and debts in lending markets, liquidity in pools, staked and restaked ETH, vaults and locked tokens. Debts count against the total.
- **NFTs:** a gallery, valued by you or by a floor price, and left out of the total unless you say otherwise.

| Needs | |
|---|---|
| Data | Each protocol's own contracts, over the same servers. |
| Keys | OpenSea or similar for NFT pictures and floor prices, optional. |
| Storage | Positions join the daily snapshot. |

**The catch:** every protocol is its own piece of work, and they keep changing. rotki says it understands more than 140. *Recommended:* the ones in your wallets first, such as Aave, Uniswap and Lido, and a clear line in the app saying which are covered.

## Phase 6: history

- **Every transaction of a wallet,** turned into events in plain words: "swapped 1 ETH for 1,577 USDC, fee 0.0004 ETH".
- **Trades, deposits and withdrawals** from exchange accounts, matched to the transfers in your wallets.
- **CSV import** for exchanges without an API or with a closed account. rotki reads files from about 15 services.
- Search, filters, notes, corrections by hand, and CSV export.

| Needs | |
|---|---|
| Data | An indexer for the list of transactions, then receipts from the servers. |
| Keys | An indexer key, except for the chains where one is free of keys. |
| Storage | SQLite, with a table of events. A busy wallet has tens of thousands. |

**The catch:** this is the largest phase and the core of rotki. See [below](#what-an-iphone-cant-reasonably-do) for why it depends on an indexer.

## Phase 7: cost basis and tax

- **Gains and losses** by first in first out, last in first out, highest cost first, or average cost.
- **Rules:** a tax-free holding period, whether crypto-to-crypto trades count, how fees and each kind of income are treated.
- **Reports** for a year, with the working behind each number, saved and exported to CSV.

| Needs | |
|---|---|
| Data | Phase 6's events, and a price for each one at its moment. |
| Keys | None beyond phase 6's. |
| Storage | Rules, prices you corrected, and saved reports. |

**The catch:** a report is only as good as the history under it. One missing deposit makes a sale look like pure profit. The report has to list what's missing rather than fill it in, as version 1 does for balances. Rules differ by country, so you'd have to say which ones matter, and the app has to say it isn't tax advice.

## Phase 8: the rest

- An address book of names for other people's addresses.
- A calendar with reminders for ENS names expiring, locks ending and vesting.
- Airdrops you can claim.
- Notes, saved filters, more graphs.
- Read-only access for AI assistants through MCP, on the Mac.

## What an iPhone can't reasonably do

| | Why | Instead |
|---|---|---|
| **Build a wallet's history from a node alone** | Transfers are found by scanning logs. Our gateway allows 10 blocks a call and 10,000 calls a day, and Ethereum has 26.7 million blocks: about 267 days, for one chain. | An indexer. |
| **Record a value every day without fail** | iOS runs background work when it likes, and not at all for an app you've swiped away. | The Mac, and filling in from old state. |
| **Work through years of history in one go** | An app has seconds in the background. The screen has to stay on for longer work. | Do it in pieces that can stop and go on, or on the Mac and sync. |
| **Run a node or a local service** | iOS doesn't allow it. rotki runs a Python service beside its window. | Connect to your own node on your network, which version 1 can. |
| **Serve other programs** (MCP) | Apps can't take connections while they're in the background. | The Mac only. |
| **Use exchange keys tied to an IP address** | A phone's address keeps changing. | A key without that limit, read-only. |

rotki itself has no phone app. Its documentation suggests running it on a computer and opening it in the phone's browser.

## What's already in place for this

- **Chains and assets have [CAIP-2](https://chainagnostic.org/CAIPs/caip-2) and [CAIP-19](https://chainagnostic.org/CAIPs/caip-19) names** (`eip155:1`, `eip155:8453/erc20:0x…`), which cover Bitcoin and Solana as well.
- **A saved source has a `kind`.** Wallets are the only one now; exchange accounts, manual balances and Bitcoin wallets become others. A version that doesn't know a kind keeps it as it is.
- **Balances, prices and valuation are separate,** and a price carries its source and time. History and cost basis add a moment to each without changing how a value is worked out.
- **Amounts are whole numbers in the smallest unit and prices are exact decimals.** No floating point goes into a value.

What isn't there yet: a database, the Keychain, background work and anything that knows a currency other than the dollar.

## Sources

Read on 27 December 2026:

- [Accounts](https://docs.rotki.com/usage-guides/portfolio/accounts), [blockchain settings](https://docs.rotki.com/usage-guides/settings/blockchain), [exchange keys](https://docs.rotki.com/usage-guides/integrations/exchange-keys), [CSV imports](https://docs.rotki.com/usage-guides/history/import-data)
- [Prices](https://docs.rotki.com/usage-guides/data-management/prices), [history events](https://docs.rotki.com/usage-guides/history/events), [profit and loss reports](https://docs.rotki.com/usage-guides/history/pnl), [accounting rules](https://docs.rotki.com/usage-guides/tax-accounting/accounting-rules)
- [rotki on a phone](https://docs.rotki.com/usage-guides/advanced/mobile), [MCP](https://docs.rotki.com/usage-guides/mcp), [plans](https://rotki.com/pricing), [integrations](https://rotki.com/integrations), [releases](https://github.com/rotki/rotki/releases)
