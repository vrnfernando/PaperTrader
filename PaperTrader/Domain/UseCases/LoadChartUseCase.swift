import Foundation

/// Candles ready for the chart, and where they came from.
struct ChartData: Hashable, Sendable {
    enum Freshness: Hashable, Sendable {
        case live
        /// The network failed; showing the cache last updated at `since`.
        case cached(since: Date)
    }

    let interval: CandleInterval
    let series: CandleSeries
    let freshness: Freshness
}

protocol LoadChartUseCase: Sendable {
    /// Fetches history for `interval`, falling back to the cache when the network fails.
    /// Throws when neither source has candles, and rethrows cancellation without falling back.
    func execute(interval: CandleInterval) async throws -> ChartData
}

struct DefaultLoadChartUseCase: LoadChartUseCase {
    static let defaultLimit = 500

    private let repository: any MarketDataRepository
    private let limit: Int

    init(repository: any MarketDataRepository, limit: Int = Self.defaultLimit) {
        self.repository = repository
        self.limit = limit
    }

    func execute(interval: CandleInterval) async throws -> ChartData {
        do {
            let candles = try await repository.historicalCandles(interval: interval, limit: limit)
            return ChartData(interval: interval, series: CandleSeries(candles), freshness: .live)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            guard let cached = await repository.cachedCandles(interval: interval), !cached.candles.isEmpty else {
                throw error
            }
            return ChartData(
                interval: interval,
                series: CandleSeries(cached.candles),
                freshness: .cached(since: cached.updatedAt)
            )
        }
    }
}
