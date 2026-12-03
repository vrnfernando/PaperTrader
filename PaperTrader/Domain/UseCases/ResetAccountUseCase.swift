import Foundation

/// Changes balances outside a trade. Implemented by `TradingEngine`, so resets are serialized with
/// orders and never interleave with one.
protocol AccountResetting: Sendable {
    /// Wipes the ledger and restores the initial wallet.
    func resetAccount() async throws
}

protocol ResetAccountUseCase: Sendable {
    /// Wipes the ledger and restores the initial wallet ($10,000 / 0 BTC).
    func execute() async throws
}

struct DefaultResetAccountUseCase: ResetAccountUseCase {
    private let resetter: any AccountResetting

    init(resetter: any AccountResetting) {
        self.resetter = resetter
    }

    func execute() async throws {
        try await resetter.resetAccount()
    }
}
