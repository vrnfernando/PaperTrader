import Foundation

/// Why an order was rejected or failed. Cases are listed in validation order.
enum TradingError: Error, Hashable, Sendable {
    /// The captured quote is older than `TradingConfig.maxQuoteAge` (or from the future).
    case stalePrice(age: Duration)
    case streamDisconnected
    /// The input amount is zero or negative.
    case invalidAmount
    /// After rounding down to `stepSize` the quantity is below `LOT_SIZE.minQty`.
    case quantityBelowMinimum(minimum: BTCAmount)
    case quantityAboveMaximum(maximum: BTCAmount)
    case notionalBelowMinimum(minimum: Money)
    case notionalAboveMaximum(maximum: Money)
    case insufficientUSD(required: Money, available: Money)
    case insufficientBTC(required: BTCAmount, available: BTCAmount)
    /// The `clientOrderId` already executed.
    case duplicateOrder
    /// Saving the trade failed; balances are unchanged.
    case persistenceFailed
    /// Exchange rules could not be loaded from the network, the cache or the app bundle.
    case rulesUnavailable
}
