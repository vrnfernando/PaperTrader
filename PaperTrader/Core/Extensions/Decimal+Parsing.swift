import Foundation

extension Decimal {
    private static let posix = Locale(identifier: "en_US_POSIX")

    /// Parses an API number string such as `"60512.34000000"` exactly, never through `Double`.
    ///
    /// Accepts an optional leading `-`, digits, and at most one `.` followed by digits. Anything
    /// else, including exponents, separators and trailing text, returns `nil` (`Decimal(string:)`
    /// alone would accept `"1.5abc"` as 1.5).
    init?(apiString text: String) {
        guard Self.isPlainDecimal(text), let value = Decimal(string: text, locale: Self.posix) else { return nil }
        self = value
    }

    private static func isPlainDecimal(_ text: String) -> Bool {
        var digits = text.utf8[...]
        if digits.first == UInt8(ascii: "-") { digits = digits.dropFirst() }
        let parts = digits.split(separator: UInt8(ascii: "."), maxSplits: 1, omittingEmptySubsequences: false)
        guard let integer = parts.first, !integer.isEmpty else { return false }
        let isDigit: (UInt8) -> Bool = { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }
        guard integer.allSatisfy(isDigit) else { return false }
        guard parts.count == 2 else { return true }
        return !parts[1].isEmpty && parts[1].allSatisfy(isDigit)
    }
}
