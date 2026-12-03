import Foundation

/// Wallet, trade ledger and valuation snapshots on the device.
protocol PortfolioRepository: Sendable {
    func loadWallet() async throws -> Wallet
    /// Saves the trade and the resulting wallet in one transaction: both or neither.
    func execute(_ trade: Trade, resulting wallet: Wallet) async throws
    /// A page of the ledger, newest first.
    func trades(limit: Int, offset: Int) async throws -> [Trade]
    /// The whole ledger, oldest first.
    func ledger() async throws -> [Trade]
    /// Clears the ledger and replaces the wallet with `initial`.
    func reset(to initial: Wallet) async throws
    func latestSnapshot() async throws -> PortfolioSnapshot?
    func saveSnapshot(_ snapshot: PortfolioSnapshot) async throws
    /// Emits after every successful `execute` or `reset`.
    func changes() -> AsyncStream<Void>
}
