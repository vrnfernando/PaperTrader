import Foundation

/// Failures of the on-device store. Thrown by `PortfolioRepository` implementations.
enum PersistenceError: Error, Hashable, Sendable {
    /// A trade with this `clientOrderId` is already in the ledger. Nothing was written.
    case duplicateOrder
    /// The wallet row does not exist yet; load the wallet first so it is seeded.
    case walletMissing
    /// A stored value could not be read back, e.g. an amount string that is not a number.
    case corruptRecord(field: String)
    /// The ledger cannot be replayed: a trade would take a balance below zero.
    case inconsistentLedger(tradeId: UUID)
}
