import Foundation

/// Balances valued at a mark price, with cost basis and P&L.
struct Portfolio: Hashable, Sendable {
    enum Valuation: Hashable, Sendable {
        /// Valued at the latest live trade price.
        case live(Price)
        /// Valued at a stored price because the stream is not delivering. An estimate.
        case lastKnown(Price, asOf: Date)
        /// No price has ever been seen.
        case unavailable

        var price: Price? {
            switch self {
            case .live(let price), .lastKnown(let price, _): price
            case .unavailable: nil
            }
        }
    }

    let wallet: Wallet
    let costBasis: CostBasis
    let valuation: Valuation
    let initialCapital: Money

    var isEstimate: Bool {
        if case .live = valuation { return false }
        return true
    }

    var averageCost: Price? { costBasis.averageCost }
    var realizedPnL: Money { costBasis.realizedPnL }

    /// `btc × price`; zero without holdings even when no price is known.
    var btcValue: Money? {
        if wallet.btc.isZero { return .zero }
        return valuation.price.map { wallet.btc * $0 }
    }

    /// `usd + btc × price`.
    var totalValue: Money? {
        btcValue.map { wallet.usd + $0 }
    }

    /// `totalValue − initialCapital`. Equals `realizedPnL + unrealizedPnL`.
    var totalPnL: Money? {
        totalValue.map { $0 - initialCapital }
    }

    /// Total P&L as a percentage of the initial capital.
    var totalPnLPercent: Decimal? {
        guard let totalPnL, initialCapital > .zero else { return nil }
        return totalPnL.amount / initialCapital.amount * 100
    }

    /// Mark-to-market gain on the BTC still held: `btc × price − cost basis`.
    var unrealizedPnL: Money? {
        btcValue.map { $0 - costBasis.totalCost }
    }
}

/// A stored valuation, used to show the last-known value while offline.
struct PortfolioSnapshot: Hashable, Sendable {
    let wallet: Wallet
    let price: Price
    let takenAt: Date

    var totalValue: Money { wallet.totalValue(at: price) }
}
