import Foundation

/// A market order as confirmed by the user.
struct OrderRequest: Hashable, Sendable {
    /// Created at confirmation; a repeated id must never execute twice.
    let clientOrderId: UUID
    let side: OrderSide
    let input: OrderInput
    let quote: PriceQuote
}
