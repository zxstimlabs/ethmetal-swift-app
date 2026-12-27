import Foundation
import Observation

/// What's typed in a wallet's address field: checked as an address, or looked up as an ENS name.
@MainActor
@Observable
public final class AddressEntry {
    public enum State: Hashable, Sendable {
        case empty
        /// Not an address or a name yet, with what's wrong once that's clear.
        case incomplete(String?)
        case lookingUp(name: String)
        case ready(Address, ensName: String?)
        case failed(String)
    }

    public private(set) var state: State = .empty
    public var text: String {
        didSet { if text != oldValue { check() } }
    }

    @ObservationIgnored private let connections: Connections
    @ObservationIgnored private let delay: Duration
    @ObservationIgnored private var lookup: Task<Void, Never>?

    public init(wallet: Wallet? = nil, connections: Connections, delay: Duration = .milliseconds(400)) {
        self.connections = connections
        self.delay = delay
        text = wallet?.address.checksummed ?? ""
        if let wallet { state = .ready(wallet.address, ensName: wallet.ensName) }
    }

    /// Waits for a lookup that's under way.
    public func settle() async {
        await lookup?.value
    }

    private func check() {
        lookup?.cancel()
        lookup = nil
        let entry = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.isEmpty else {
            state = .empty
            return
        }
        do {
            state = .ready(try Address(parsing: entry), ensName: nil)
        } catch .badChecksum {
            state = .failed("This address has a typo: its capital letters don't match its checksum.")
        } catch {
            if ENSResolver.looksLikeName(entry) {
                lookUp(entry)
            } else {
                state = .incomplete(Self.problem(with: entry))
            }
        }
    }

    private static func problem(with entry: String) -> String? {
        guard entry.hasPrefix("0x") else { return nil }
        if entry.dropFirst(2).contains(where: { !$0.isHexDigit || !$0.isASCII }) { return "An address only has the digits 0–9 and a–f after 0x." }
        return entry.count > 42 ? "That's too long for an address." : nil
    }

    private func lookUp(_ name: String) {
        state = .lookingUp(name: name)
        lookup = Task {
            do {
                // Wait for a pause in typing, so half a name isn't looked up.
                try await Task.sleep(for: delay)
                let resolved = try await connections.ens.resolve(name)
                try Task.checkCancellation()
                state = resolved.map { .ready($0.address, ensName: $0.name) } ?? .failed("“\(name)” has no Ethereum address.")
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed(error.localizedDescription)
            }
        }
    }
}
