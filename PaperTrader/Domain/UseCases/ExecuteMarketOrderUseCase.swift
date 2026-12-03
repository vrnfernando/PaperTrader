import Foundation

/// Executes market orders. Implemented by the `TradingEngine` actor, the only code allowed to
/// change balances: it serializes orders, enforces idempotency and saves atomically.
protocol TradeExecuting: Sendable {
    func execute(_ request: OrderRequest) async throws(TradingError) -> Trade
}

protocol ExecuteMarketOrderUseCase: Sendable {
    /// Executes `request` at exactly `request.quote.price`, locally, with no network call.
    func execute(_ request: OrderRequest) async throws(TradingError) -> Trade
}

struct DefaultExecuteMarketOrderUseCase: ExecuteMarketOrderUseCase {
    private let executor: any TradeExecuting

    init(executor: any TradeExecuting) {
        self.executor = executor
    }

    func execute(_ request: OrderRequest) async throws(TradingError) -> Trade {
        try await executor.execute(request)
    }
}
