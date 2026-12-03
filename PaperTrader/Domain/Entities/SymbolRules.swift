import Foundation

/// Exchange order rules for a symbol, read from Binance `exchangeInfo` filters.
/// The local engine enforces the same rules as the real exchange.
struct SymbolRules: Hashable, Sendable {
    let symbol: String
    /// `PRICE_FILTER.tickSize`.
    let tickSize: Decimal
    /// `LOT_SIZE.minQty`.
    let minQuantity: BTCAmount
    /// `LOT_SIZE.maxQty`.
    let maxQuantity: BTCAmount
    /// `LOT_SIZE.stepSize`.
    let stepSize: Decimal
    /// `NOTIONAL.minNotional` (or legacy `MIN_NOTIONAL.minNotional`).
    let minNotional: Money
    /// `NOTIONAL.maxNotional`, when the exchange sets one.
    let maxNotional: Money?

    /// Rounds a raw quantity down to the step size, so the user is never charged for more than
    /// they can afford. Negative input yields zero.
    func roundQuantity(_ raw: Decimal) -> BTCAmount {
        (BTCAmount(raw) ?? .zero).floored(toStep: stepSize)
    }
}
