import Foundation

/// Historical and reference market data. Implementations throw `MarketDataError`.
protocol MarketDataRepository: Sendable {
    /// The latest `limit` candles from the exchange, oldest first. Successful results are cached.
    func historicalCandles(interval: CandleInterval, limit: Int) async throws -> [Candle]
    /// Up to `limit` candles opening at or after `start`, oldest first, used to fill the gap after
    /// a reconnect. The fetched candles are merged into the cache by `openTime`.
    func candles(interval: CandleInterval, since start: Date, limit: Int) async throws -> [Candle]
    /// The last successfully fetched candles for `interval`, if any.
    func cachedCandles(interval: CandleInterval) async -> CachedCandles?
    func stats24h() async throws -> MarketStats
    /// A REST price to seed the screen before the live stream connects. Never used for orders.
    func latestPrice() async throws -> Price
    /// Exchange order rules; falls back to cached or bundled rules when offline.
    func symbolRules() async throws -> SymbolRules
}
