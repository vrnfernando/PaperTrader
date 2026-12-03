import Foundation

/// How the user sized an order.
enum OrderInput: Hashable, Sendable {
    /// Buy: the most to spend, fee included. Sell: the dollar proceeds to aim for.
    case usd(Money)
    /// The bitcoin quantity to buy or sell.
    case btc(BTCAmount)
}

/// Quick-pick share of the available balance.
enum OrderFraction: Hashable, Sendable, CaseIterable {
    case quarter
    case half
    case threeQuarters
    case max

    var multiplier: Decimal {
        switch self {
        case .quarter: Decimal(25) / 100
        case .half: Decimal(50) / 100
        case .threeQuarters: Decimal(75) / 100
        case .max: 1
        }
    }
}
