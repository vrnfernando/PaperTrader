import Foundation

/// A non-negative quantity of bitcoin with satoshi (8-decimal) precision.
struct BTCAmount: Hashable, Comparable, Sendable {
    static let fractionDigits = 8
    static let zero = BTCAmount(uncheckedValue: 0)

    let value: Decimal

    /// Returns `nil` for a negative value. Digits beyond one satoshi are truncated.
    init?(_ value: Decimal) {
        guard value >= 0 else { return nil }
        self.value = value.rounded(scale: Self.fractionDigits, mode: .down)
    }

    private init(uncheckedValue: Decimal) {
        value = uncheckedValue
    }

    var isZero: Bool { value == 0 }

    /// Rounds down to a multiple of the exchange `stepSize`.
    func floored(toStep step: Decimal) -> BTCAmount {
        BTCAmount(value.floored(toMultipleOf: step)) ?? .zero
    }

    /// `nil` when the result would be negative.
    func subtracting(_ other: BTCAmount) -> BTCAmount? {
        BTCAmount(value - other.value)
    }

    static func < (lhs: BTCAmount, rhs: BTCAmount) -> Bool { lhs.value < rhs.value }
    static func + (lhs: BTCAmount, rhs: BTCAmount) -> BTCAmount { BTCAmount(uncheckedValue: lhs.value + rhs.value) }
    static func += (lhs: inout BTCAmount, rhs: BTCAmount) { lhs = lhs + rhs }
}
