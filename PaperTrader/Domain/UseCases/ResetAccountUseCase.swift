import Foundation

protocol ResetAccountUseCase: Sendable {
    /// Wipes the ledger and restores the initial wallet ($10,000 / 0 BTC).
    func execute() async throws
}

struct DefaultResetAccountUseCase: ResetAccountUseCase {
    private let repository: any PortfolioRepository
    private let config: TradingConfig

    init(repository: any PortfolioRepository, config: TradingConfig) {
        self.repository = repository
        self.config = config
    }

    func execute() async throws {
        try await repository.reset(to: config.initialWallet)
    }
}
