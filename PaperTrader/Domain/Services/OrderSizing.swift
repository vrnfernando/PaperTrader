import Foundation

/// Turns a quick-pick fraction into an order input.
enum OrderSizing {
    /// Buy: a share of the USD balance (the planner fits the fee inside it).
    /// Sell: a share of the BTC balance, rounded down to the step size. `.max` sells everything.
    static func input(
        for fraction: OrderFraction,
        side: OrderSide,
        wallet: Wallet,
        rules: SymbolRules
    ) -> OrderInput {
        switch side {
        case .buy:
            .usd(wallet.usd * fraction.multiplier)
        case .sell:
            .btc(rules.roundQuantity(wallet.btc.value * fraction.multiplier))
        }
    }
}
