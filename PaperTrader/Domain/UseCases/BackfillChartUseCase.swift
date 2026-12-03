import Foundation

/// Candles that close the gap between the chart and the exchange after a reconnect.
struct ChartBackfill: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        /// Merge `candles` into the shown series by `openTime`.
        case merge
        /// The gap was too long to fill: `candles` is a fresh history that replaces the series.
        case replace
    }

    let kind: Kind
    let candles: [Candle]

    /// Applies the backfill to `series`.
    func applied(to series: CandleSeries) -> CandleSeries {
        switch kind {
        case .merge:
            var merged = series
            merged.merge(candles)
            return merged
        case .replace:
            return CandleSeries(candles)
        }
    }
}

protocol BackfillChartUseCase: Sendable {
    /// Fetches the candles from `lastOpenTime` (inclusive, so the forming candle is refreshed and
    /// nothing is skipped) up to now. With no `lastOpenTime`, or a gap longer than one page, it
    /// returns a fresh history to replace the series, so the result never has a hole.
    func execute(interval: CandleInterval, lastOpenTime: Date?) async throws -> ChartBackfill
}

struct DefaultBackfillChartUseCase: BackfillChartUseCase {
    /// Binance returns at most 1,000 klines per request.
    static let pageLimit = 1_000

    private let repository: any MarketDataRepository
    private let clock: any Clock
    private let historyLimit: Int

    init(
        repository: any MarketDataRepository,
        clock: any Clock,
        historyLimit: Int = DefaultLoadChartUseCase.defaultLimit
    ) {
        self.repository = repository
        self.clock = clock
        self.historyLimit = historyLimit
    }

    func execute(interval: CandleInterval, lastOpenTime: Date?) async throws -> ChartBackfill {
        let pageSpan = interval.duration * (Self.pageLimit - 1)
        guard let lastOpenTime, clock.now.timeIntervalSince(lastOpenTime) < pageSpan.timeInterval else {
            let fresh = try await repository.historicalCandles(interval: interval, limit: historyLimit)
            return ChartBackfill(kind: .replace, candles: fresh)
        }
        let candles = try await repository.candles(interval: interval, since: lastOpenTime, limit: Self.pageLimit)
        return ChartBackfill(kind: .merge, candles: candles)
    }
}
