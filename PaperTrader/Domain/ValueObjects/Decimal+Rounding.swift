import Foundation

extension Decimal {
    /// Rounds to `scale` fractional digits.
    ///
    /// `.plain` rounds half away from zero ("half-up" for positive amounts), `.down` truncates
    /// toward zero for positive values.
    func rounded(scale: Int, mode: NSDecimalNumber.RoundingMode) -> Decimal {
        var input = self
        var result = Decimal()
        NSDecimalRound(&result, &input, scale, mode)
        return result
    }

    /// The largest multiple of `step` that is not greater than this (non-negative) value.
    /// Returns the value unchanged when `step` is not positive.
    func floored(toMultipleOf step: Decimal) -> Decimal {
        guard step > 0 else { return self }
        return (self / step).rounded(scale: 0, mode: .down) * step
    }
}
