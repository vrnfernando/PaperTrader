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

extension TradingError {
    /// A short, actionable message for the trade panel.
    var userMessage: String {
        switch self {
        case .stalePrice:
            return String(localized: "The price is out of date. Wait for a live price and try again.")
        case .streamDisconnected:
            return String(localized: "Trading is paused while the live price is unavailable.")
        case .invalidAmount:
            return String(localized: "Enter an amount greater than zero.")
        case .quantityBelowMinimum(let minimum):
            return String(localized: "The minimum order is \(minimum.value.description) BTC.")
        case .quantityAboveMaximum(let maximum):
            return String(localized: "The maximum order is \(maximum.value.description) BTC.")
        case .notionalBelowMinimum(let minimum):
            return String(localized: "The minimum order value is \(minimum.amount.description) USD.")
        case .notionalAboveMaximum(let maximum):
            return String(localized: "The maximum order value is \(maximum.amount.description) USD.")
        case .insufficientUSD:
            return String(localized: "Not enough USD for this order.")
        case .insufficientBTC:
            return String(localized: "Not enough BTC for this order.")
        case .duplicateOrder:
            return String(localized: "This order was already placed.")
        case .persistenceFailed:
            return String(localized: "The order couldn't be saved. Your balances are unchanged.")
        case .rulesUnavailable:
            return String(localized: "Order rules are unavailable. Check your connection and try again.")
        }
    }
}
