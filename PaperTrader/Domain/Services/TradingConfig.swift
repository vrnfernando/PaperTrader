import Foundation

/// Tunable trading parameters.
struct TradingConfig: Hashable, Sendable {
    /// No fee, quotes valid for 5 seconds, $10,000 / 0 BTC starting wallet.
    static let standard = TradingConfig(uncheckedFeeRate: 0, maxQuoteAge: .seconds(5), initialWallet: .initial)

    /// Fee as a fraction of notional, charged in USD on both sides. `0.001` is 0.1 %.
    let feeRate: Decimal
    /// The oldest a captured quote may be when the order executes.
    let maxQuoteAge: Duration
    let initialWallet: Wallet

    /// Returns `nil` unless `0 ≤ feeRate < 1` and `maxQuoteAge > 0`.
    init?(feeRate: Decimal, maxQuoteAge: Duration, initialWallet: Wallet = .initial) {
        let isFeeRateValid = feeRate >= 0 && feeRate < 1
        guard isFeeRateValid, maxQuoteAge > .zero else { return nil }
        self.init(uncheckedFeeRate: feeRate, maxQuoteAge: maxQuoteAge, initialWallet: initialWallet)
    }

    private init(uncheckedFeeRate: Decimal, maxQuoteAge: Duration, initialWallet: Wallet) {
        self.feeRate = uncheckedFeeRate
        self.maxQuoteAge = maxQuoteAge
        self.initialWallet = initialWallet
    }

    /// The baseline for P&L.
    var initialCapital: Money { initialWallet.usd }
}
