import Foundation

/// One OHLCV candle. Times are exchange (server) times.
struct Candle: Hashable, Sendable {
    let interval: CandleInterval
    let openTime: Date
    let closeTime: Date
    let open: Price
    let high: Price
    let low: Price
    let close: Price
    /// Base-asset (BTC) volume.
    let volume: BTCAmount
    /// `false` while the candle is still forming.
    let isClosed: Bool
}

/// Candles read from the on-device cache.
struct CachedCandles: Hashable, Sendable {
    let candles: [Candle]
    let updatedAt: Date
}
