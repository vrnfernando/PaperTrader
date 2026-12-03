import Foundation

/// Historical and reference market data. Implementations throw `MarketDataError`.
protocol MarketDataRepository: Sendable {
    /// The latest `limit` candles from the exchange, oldest first. Successful results are cached.
    func historicalCandles(interval: CandleInterval, limit: Int) async throws -> [Candle]
    /// The last successfully fetched candles for `interval`, if any.
    func cachedCandles(interval: CandleInterval) async -> CachedCandles?
    func stats24h() async throws -> MarketStats
    /// Exchange order rules; falls back to cached or bundled rules when offline.
    func symbolRules() async throws -> SymbolRules
}
