import Foundation

/// One executed market order: a ledger entry. Amounts are stored at full precision.
struct Trade: Identifiable, Hashable, Sendable {
    let id: UUID
    let clientOrderId: UUID
    let side: OrderSide
    /// The exact `@trade` price captured on confirmation.
    let price: Price
    let btcQuantity: BTCAmount
    /// `price × btcQuantity`, before fees.
    let usdNotional: Money
    /// Always charged in USD.
    let fee: Money
    let executedAt: Date
    let priceSourceTradeId: Int64
    let usdBalanceAfter: Money
    let btcBalanceAfter: BTCAmount
}
