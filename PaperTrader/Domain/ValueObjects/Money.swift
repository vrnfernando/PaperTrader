import Foundation

/// An amount of US dollars.
///
/// Signed, because it also expresses profit and loss. Full precision is kept in calculations
/// and storage; `roundedToCents` is for display only (ADR-006).
struct Money: Hashable, Comparable, Sendable {
    static let zero = Money(0)

    let amount: Decimal

    init(_ amount: Decimal) {
        self.amount = amount
    }

    /// Rounded half-up (half away from zero) to whole cents.
    var roundedToCents: Money {
        Money(amount.rounded(scale: 2, mode: .plain))
    }

    var isNegative: Bool { amount < 0 }

    static func < (lhs: Money, rhs: Money) -> Bool { lhs.amount < rhs.amount }
    static func + (lhs: Money, rhs: Money) -> Money { Money(lhs.amount + rhs.amount) }
    static func - (lhs: Money, rhs: Money) -> Money { Money(lhs.amount - rhs.amount) }
    static prefix func - (value: Money) -> Money { Money(-value.amount) }
    static func += (lhs: inout Money, rhs: Money) { lhs = lhs + rhs }
    static func -= (lhs: inout Money, rhs: Money) { lhs = lhs - rhs }

    /// Scales by a plain factor, such as a fee rate or a fraction of a balance.
    static func * (lhs: Money, rhs: Decimal) -> Money { Money(lhs.amount * rhs) }
}
