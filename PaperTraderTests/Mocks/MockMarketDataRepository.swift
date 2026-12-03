import Foundation
@testable import PaperTrader

final class MockMarketDataRepository: MarketDataRepository {
    enum CandlesOutcome: Sendable {
        case success([Candle])
        case failure(MarketDataError)
        case cancelled
    }

    struct State: Sendable {
        var candlesOutcome = CandlesOutcome.success([])
        var cached: CachedCandles?
        var stats: MarketStats?
        var latestPrice: Price?
        var rules: SymbolRules?
        var requests: [(interval: CandleInterval, limit: Int)] = []
        var backfillOutcome = CandlesOutcome.success([])
        var backfillRequests: [(interval: CandleInterval, since: Date)] = []
        var statsRequests = 0
    }

    let state = Locked(State())

    func historicalCandles(interval: CandleInterval, limit: Int) async throws -> [Candle] {
        let outcome = state.withLock {
            $0.requests.append((interval, limit))
            return $0.candlesOutcome
        }
        switch outcome {
        case .success(let candles): return candles
        case .failure(let error): throw error
        case .cancelled: throw CancellationError()
        }
    }

    func candles(interval: CandleInterval, since start: Date, limit _: Int) async throws -> [Candle] {
        let outcome = state.withLock {
            $0.backfillRequests.append((interval, start))
            return $0.backfillOutcome
        }
        switch outcome {
        case .success(let candles): return candles
        case .failure(let error): throw error
        case .cancelled: throw CancellationError()
        }
    }

    func cachedCandles(interval _: CandleInterval) async -> CachedCandles? {
        state.current.cached
    }

    func stats24h() async throws -> MarketStats {
        let stats = state.withLock {
            $0.statsRequests += 1
            return $0.stats
        }
        guard let stats else { throw MockError.notConfigured }
        return stats
    }

    func latestPrice() async throws -> Price {
        guard let price = state.current.latestPrice else { throw MockError.notConfigured }
        return price
    }

    func symbolRules() async throws -> SymbolRules {
        guard let rules = state.current.rules else { throw MockError.notConfigured }
        return rules
    }
}
