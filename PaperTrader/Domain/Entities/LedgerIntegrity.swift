import Foundation

/// The result of checking the stored wallet against its integrity seal (ADR-011).
enum LedgerIntegrity: Hashable, Sendable {
    case valid
    /// The wallet, the ledger or the seal changed outside the app, or the seal key was lost.
    /// Offer to rebuild the wallet from the ledger, or to reset.
    case mismatch
}
