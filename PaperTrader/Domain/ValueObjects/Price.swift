import Foundation

/// A strictly positive BTC price in US dollars.
struct Price: Hashable, Comparable, Sendable {
    let value: Decimal

    /// Returns `nil` unless `value` is greater than zero.
    init?(_ value: Decimal) {
        guard value > 0 else { return nil }
        self.value = value
    }

    static func < (lhs: Price, rhs: Price) -> Bool { lhs.value < rhs.value }

    /// The dollar value of a quantity at this price, at full precision.
    static func * (lhs: Price, rhs: BTCAmount) -> Money { Money(lhs.value * rhs.value) }
    static func * (lhs: BTCAmount, rhs: Price) -> Money { rhs * lhs }
}
