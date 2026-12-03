import Foundation
import OSLog

/// `PortfolioRepository` over `PortfolioStore`, sealing every write with `LedgerSigning`.
final class SwiftDataPortfolioRepository: PortfolioRepository {
    private let store: PortfolioStore
    private let signer: any LedgerSigning
    private let clock: any Clock
    private let initialWallet: Wallet
    private let changeBroadcaster = Broadcaster<Void>(bufferSize: 1, replaysLatest: false)

    init(store: PortfolioStore, signer: any LedgerSigning, clock: any Clock, initialWallet: Wallet = .initial) {
        self.store = store
        self.signer = signer
        self.clock = clock
        self.initialWallet = initialWallet
    }

    /// Seeds the initial wallet on first launch. Safe to call any number of times.
    @discardableResult
    func seedIfNeeded() async throws -> Bool {
        let seeded = try await store.seedIfNeeded(initialWallet, signer: signer, at: clock.now)
        if seeded { Log.persistence.info("Seeded the initial wallet") }
        return seeded
    }

    func loadWallet() async throws -> Wallet {
        if let state = try await store.walletState() { return state.wallet }
        try await seedIfNeeded()
        guard let state = try await store.walletState() else { throw PersistenceError.walletMissing }
        return state.wallet
    }

    func execute(_ trade: Trade, resulting wallet: Wallet) async throws {
        try await store.execute(trade, resulting: wallet, signer: signer, at: clock.now)
        changeBroadcaster.yield(())
    }

    func trades(limit: Int, offset: Int) async throws -> [Trade] {
        try await store.trades(limit: limit, offset: offset)
    }

    func ledger() async throws -> [Trade] {
        try await store.ledger()
    }

    func reset(to initial: Wallet) async throws {
        try await store.reset(to: initial, signer: signer, at: clock.now)
        Log.persistence.info("Account reset")
        changeBroadcaster.yield(())
    }

    func latestSnapshot() async throws -> PortfolioSnapshot? {
        try await store.latestSnapshot()
    }

    func saveSnapshot(_ snapshot: PortfolioSnapshot) async throws {
        try await store.saveSnapshot(snapshot)
    }

    func verifyIntegrity() async throws -> LedgerIntegrity {
        // Nothing stored yet: seeding will create a sealed wallet.
        guard let state = try await store.walletState() else { return .valid }
        guard let seal = state.seal, try signer.isValid(seal, for: state.ledger) else {
            Log.persistence.error("Wallet failed its integrity check")
            return .mismatch
        }
        return .valid
    }

    func rebuildWalletFromLedger() async throws -> Wallet {
        let wallet = try LedgerReplay.wallet(replaying: try await store.ledger(), from: initialWallet)
        try await store.replaceWallet(with: wallet, signer: signer, at: clock.now)
        Log.persistence.notice("Wallet rebuilt from the ledger")
        changeBroadcaster.yield(())
        return wallet
    }

    func changes() -> AsyncStream<Void> {
        changeBroadcaster.subscribe()
    }
}
