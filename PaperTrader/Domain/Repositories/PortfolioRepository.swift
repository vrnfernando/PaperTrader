import Foundation

/// Wallet, trade ledger and valuation snapshots on the device.
protocol PortfolioRepository: Sendable {
    /// The stored wallet. On first launch this seeds the initial wallet, exactly once.
    func loadWallet() async throws -> Wallet
    /// Saves the trade and the resulting wallet in one transaction: both or neither.
    /// Throws `PersistenceError.duplicateOrder` when the `clientOrderId` is already in the ledger.
    func execute(_ trade: Trade, resulting wallet: Wallet) async throws
    /// A page of the ledger, newest first.
    func trades(limit: Int, offset: Int) async throws -> [Trade]
    /// The whole ledger, oldest first.
    func ledger() async throws -> [Trade]
    /// Clears the ledger and replaces the wallet with `initial`.
    func reset(to initial: Wallet) async throws
    func latestSnapshot() async throws -> PortfolioSnapshot?
    func saveSnapshot(_ snapshot: PortfolioSnapshot) async throws
    /// Checks the stored wallet against its integrity seal.
    func verifyIntegrity() async throws -> LedgerIntegrity
    /// Replays the ledger from the initial wallet, stores the result with a fresh seal and returns it.
    func rebuildWalletFromLedger() async throws -> Wallet
    /// Emits after every successful `execute`, `reset` or rebuild.
    func changes() -> AsyncStream<Void>
}
