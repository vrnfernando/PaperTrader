import Foundation

/// Rolling 24-hour statistics for the header.
struct MarketStats: Hashable, Sendable {
    let lastPrice: Price
    /// Percent, e.g. `2.15` for +2.15 %.
    let priceChangePercent: Decimal
    let highPrice: Price
    let lowPrice: Price
    let volume: BTCAmount
    let updatedAt: Date
}
