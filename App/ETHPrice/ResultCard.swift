import EthmetalKit
import SwiftUI

/// The price that was looked up, and everything it came from.
struct ResultCard: View {
    let zone: Zone
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.ethPrice.lookup {
        case .idle: EmptyView()
        case .loading:
            Card("ETH in USDC") {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(progress).foregroundStyle(.secondary)
                }
                .font(.mono(.footnote))
                .padding(16)
            }
        case let .failed(message, hint):
            Card("ETH in USDC") { NoticeRow(title: message, detail: hint).padding(16) }
        case let .loaded(result):
            Card("ETH in USDC") { loaded(result) }
        }
    }

    private var progress: String {
        switch model.ethPrice.progress {
        case nil, .findingBlock(probes: 0): "Finding the block"
        case let .findingBlock(probes): "Finding the block (\(probes) checked)"
        case let .reading(pool): "Reading \(pool.label)"
        case let .readingEvents(pool): "No old state here. Looking for \(pool.label)'s last trade"
        }
    }

    private func loaded(_ result: ETHPriceResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Units.price(result.price))
                .font(.mono(.largeTitle, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .textSelection(.enabled)
                .accessibilityIdentifier("eth-price")
            if result.reading.isThin {
                NoticeRow(title: "This pool was thin", detail: "It held under $100,000 of USDC, so its price may be stale or moved by a single trade.")
            }
            ForEach(result.skipped, id: \.pool) { skipped in
                NoticeRow(title: "\(skipped.pool.label) was skipped", detail: "It was \(skipped.reason).")
            }
            Hairline()
            Fact("Block") {
                Link(destination: Chain.ethereum.explorerURL(forBlock: result.block.number)) {
                    Text(Units.grouped(result.block.number)).underline()
                }
                .foregroundStyle(.primary)
            }
            Fact("Block time", zone.text(result.block.timestamp))
            if result.block.timestamp != result.target {
                Fact("Asked for", "\(zone.text(result.target)), \(result.target - result.block.timestamp) s later")
            }
            Fact("Pool", result.pool.label)
            Fact("Pool contract") { AddressText(address: result.pool.address, style: .caption) }
            Fact("Checked", "Matches Uniswap's factory")
            switch result.average {
            case let .available(price, _): Fact("30-minute average", Units.price(price))
            case let .unavailable(reason): Fact("30-minute average", reason)
            case nil: EmptyView()
            }
            Fact("Read from", origin(result.origin))
            Fact("Took", took(result))
            Hairline()
            RawValues(result: result)
            Hairline()
            ProofPanel()
        }
        .padding(16)
    }

    private func took(_ result: ETHPriceResult) -> String {
        let seconds = Double(result.duration.components.seconds) + Double(result.duration.components.attoseconds) / 1e18
        let time = String(format: "%.1f s", seconds)
        return result.probes == 0 ? time : "\(time), \(result.probes) blocks checked"
    }

    private func origin(_ origin: PriceOrigin) -> String {
        switch origin {
        case .state: "The pool's state after this block"
        case let .event(name, block, _): "The last \(name) event, in block \(Units.grouped(block))"
        }
    }
}

private struct RawValues: View {
    let result: ETHPriceResult

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                switch result.reading {
                case let .v3(sqrtPriceX96, tick, liquidity):
                    Fact("sqrtPriceX96", String(sqrtPriceX96))
                    Fact("tick", String(tick))
                    Fact("liquidity", String(liquidity))
                case let .v2(usdc, weth):
                    Fact("reserve USDC", Units.format(usdc, decimals: 6))
                    Fact("reserve WETH", Units.format(weth, decimals: 18))
                case let .v1(usdc, ether):
                    Fact("balance USDC", Units.format(usdc, decimals: 6))
                    Fact("balance ETH", Units.format(ether, decimals: 18))
                }
                Fact("exact price", result.price.description)
                Fact("block hash", result.block.hash.hex)
            }
            .textSelection(.enabled)
            .padding(.top, 8)
        } label: {
            Text("Raw values").font(.mono(.footnote, weight: .medium))
        }
        .tint(.primary)
    }
}

/// Asks for a Merkle proof of the values and checks it on this device.
private struct ProofPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.ethPrice.proof {
            case .idle:
                button("Prove it")
                note("Checks these values against the block's state root with a Merkle proof, on this device. The server can't make up a price that passes.")
            case .loading:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Getting and checking the proof").foregroundStyle(.secondary)
                }
                .font(.mono(.footnote))
            case let .failed(message, hint):
                NoticeRow(title: message, detail: hint)
                button("Try again")
            case let .loaded(proof):
                Label(proof.isValid ? "Proven from the block's state root" : "The server's values don't match the proof", systemImage: proof.isValid ? "checkmark.seal" : "xmark.seal")
                    .font(.mono(.footnote, weight: .semibold))
                    .foregroundStyle(proof.isValid ? Color.primary : .failure)
                    .accessibilityIdentifier("proof")
                ForEach(proof.checks) { check in
                    Fact(check.label) { Text((check.isMatch ? "✓ " : "✗ ") + String(check.proven)) }
                }
                if case let .loaded(result) = model.ethPrice.lookup { Fact("state root", result.block.stateRoot.hex) }
                note("The state root itself comes from the server. Compare the block's hash with another source to rule that out too.")
            }
        }
    }

    private func button(_ title: String) -> some View {
        Button(title) { model.ethPrice.prove() }.buttonStyle(.chip)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.mono(.caption))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
