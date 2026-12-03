import Foundation

/// Average-cost accounting over the ledger.
///
/// Buys add their notional plus fee to the cost of the holding. Sells remove cost in proportion
/// to the quantity sold and book `proceeds − fee − cost removed` as realized P&L.
struct CostBasis: Hashable, Sendable {
    private(set) var quantity: BTCAmount = .zero
    /// Total cost of the BTC currently held, fees included.
    private(set) var totalCost: Money = .zero
    private(set) var realizedPnL: Money = .zero

    init() {}

    /// Replays trades in execution order.
    init(trades: some Sequence<Trade>) {
        for trade in trades.sorted(by: { $0.executedAt < $1.executedAt }) {
            apply(trade)
        }
    }

    /// `totalCost / quantity`, or `nil` with nothing held.
    var averageCost: Price? {
        guard !quantity.isZero else { return nil }
        return Price(totalCost.amount / quantity.value)
    }

    mutating func apply(_ trade: Trade) {
        switch trade.side {
        case .buy:
            quantity += trade.btcQuantity
            totalCost += trade.usdNotional + trade.fee
        case .sell:
            let sold = min(trade.btcQuantity, quantity)
            // Multiply before dividing so whole-ratio sells stay exact (0.1 / 0.3 does not).
            let costRemoved = quantity.isZero ? Money.zero : Money(totalCost.amount * sold.value / quantity.value)
            realizedPnL += trade.usdNotional - trade.fee - costRemoved
            quantity = quantity.subtracting(sold) ?? .zero
            // Drop any division residue once the position is closed.
            totalCost = quantity.isZero ? .zero : totalCost - costRemoved
        }
    }
}
