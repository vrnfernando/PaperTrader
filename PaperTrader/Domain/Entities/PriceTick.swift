import Foundation

/// One `@trade` event from the live stream.
struct PriceTick: Hashable, Sendable {
    let price: Price
    let quantity: BTCAmount
    let tradeId: Int64
    /// Exchange trade time.
    let tradeTime: Date
    /// Monotonic receive time (`Clock.uptime`).
    let receivedAt: Duration

    var quote: PriceQuote {
        PriceQuote(price: price, tradeId: tradeId, receivedAt: receivedAt)
    }
}
