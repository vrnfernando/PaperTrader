import Foundation

/// The user's balances. Neither balance can be negative.
struct Wallet: Hashable, Sendable {
    /// $10,000.00 and 0 BTC: the starting point and the reset target.
    static let initial = Wallet(uncheckedUSD: Money(10_000), btc: .zero)

    let usd: Money
    let btc: BTCAmount

    /// Returns `nil` when `usd` is negative.
    init?(usd: Money, btc: BTCAmount) {
        guard !usd.isNegative else { return nil }
        self.init(uncheckedUSD: usd, btc: btc)
    }

    private init(uncheckedUSD usd: Money, btc: BTCAmount) {
        self.usd = usd
        self.btc = btc
    }

    /// `usd + btc × price`.
    func totalValue(at price: Price) -> Money {
        usd + btc * price
    }
}
