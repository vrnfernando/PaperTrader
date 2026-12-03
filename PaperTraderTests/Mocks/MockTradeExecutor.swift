import Foundation
@testable import PaperTrader

final class MockTradeExecutor: TradeExecuting {
    struct State: Sendable {
        var result: Result<Trade, TradingError> = .failure(.persistenceFailed)
        var requests: [OrderRequest] = []
    }

    let state = Locked(State())

    func execute(_ request: OrderRequest) async throws(TradingError) -> Trade {
        let result = state.withLock {
            $0.requests.append(request)
            return $0.result
        }
        return try result.get()
    }
}
