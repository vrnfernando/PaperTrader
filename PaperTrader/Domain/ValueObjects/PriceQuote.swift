import Foundation

/// An immutable copy of the latest `@trade` event, captured when the user confirms an order.
/// Orders execute at exactly this price.
struct PriceQuote: Hashable, Sendable {
    let price: Price
    /// Binance trade id the price came from.
    let tradeId: Int64
    /// Monotonic receive time (`Clock.uptime`), used only for freshness checks.
    let receivedAt: Duration

    func age(atUptime uptime: Duration) -> Duration {
        uptime - receivedAt
    }
}
