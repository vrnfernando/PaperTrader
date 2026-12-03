import CryptoKit
import Foundation
import os

/// What the integrity seal covers: the balances, the newest trade and the number of trades.
struct LedgerState: Hashable, Sendable {
    let wallet: Wallet
    let latestTradeId: UUID?
    let tradeCount: Int

    /// A fixed, versioned text encoding. Amounts use `Decimal.description`, as they are stored.
    var canonicalData: Data {
        let lines = [
            "PaperTrader.ledger.v1",
            "usd=\(wallet.usd.amount.description)",
            "btc=\(wallet.btc.value.description)",
            "latestTrade=\(latestTradeId?.uuidString ?? "none")",
            "tradeCount=\(tradeCount)"
        ]
        return Data(lines.joined(separator: "\n").utf8)
    }
}

/// Seals ledger state so changes made outside the app can be detected (ADR-011).
protocol LedgerSigning: Sendable {
    func seal(_ state: LedgerState) throws -> Data
    func isValid(_ seal: Data, for state: LedgerState) throws -> Bool
}

/// HMAC-SHA256 with a random 256-bit key kept in the Keychain. The key is created on first use.
final class HMACLedgerSigner: LedgerSigning {
    static let keyName = "ledger-integrity-key"

    private let keychain: any KeychainStore
    private let cachedKey = OSAllocatedUnfairLock<Data?>(initialState: nil)

    init(keychain: any KeychainStore) {
        self.keychain = keychain
    }

    func seal(_ state: LedgerState) throws -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: state.canonicalData, using: try key()))
    }

    func isValid(_ seal: Data, for state: LedgerState) throws -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(seal, authenticating: state.canonicalData, using: try key())
    }

    /// Reads the key, creating and storing one on first use. Throws `KeychainError` when locked.
    private func key() throws -> SymmetricKey {
        let bytes = try cachedKey.withLock { cached throws -> Data in
            if let cached { return cached }
            let bytes = try keychain.data(forKey: Self.keyName) ?? createKey()
            cached = bytes
            return bytes
        }
        return SymmetricKey(data: bytes)
    }

    private func createKey() throws -> Data {
        let bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        try keychain.set(bytes, forKey: Self.keyName)
        return bytes
    }
}
