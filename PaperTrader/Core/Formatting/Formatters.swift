import Foundation

/// Display formatting for money, bitcoin and percentages. Always "USD", never the exchange's
/// "USDT". Numbers are rounded only here, for display.
enum Formatters {
    /// `$60,512.34` in the user's locale.
    static func usd(_ money: Money, locale: Locale = .autoupdatingCurrent) -> String {
        usd(money.amount, locale: locale)
    }

    static func usd(_ amount: Decimal, locale: Locale = .autoupdatingCurrent) -> String {
        amount.formatted(.currency(code: "USD").locale(locale).precision(.fractionLength(2)))
    }

    static func usd(_ price: Price, locale: Locale = .autoupdatingCurrent) -> String {
        usd(price.value, locale: locale)
    }

    /// `0.00412 BTC`: up to 8 decimals, trailing zeros trimmed, at least 2.
    static func btc(_ amount: BTCAmount, locale: Locale = .autoupdatingCurrent, symbol: Bool = true) -> String {
        let number = amount.value.formatted(.number.locale(locale).precision(.fractionLength(2...BTCAmount.fractionDigits)))
        return symbol ? "\(number) BTC" : number
    }

    /// `+2.15%` / `−1.30%` with an explicit sign.
    static func percent(_ value: Decimal, locale: Locale = .autoupdatingCurrent) -> String {
        let number = (value / 100).formatted(
            .percent.locale(locale).precision(.fractionLength(2)).sign(strategy: .always(includingZero: false))
        )
        return number
    }

    /// `+$12.34` / `-$5.00`.
    static func signedUSD(_ money: Money, locale: Locale = .autoupdatingCurrent) -> String {
        money.amount.formatted(
            .currency(code: "USD").locale(locale).precision(.fractionLength(2)).sign(strategy: .always())
        )
    }

    /// Spoken form for VoiceOver, e.g. "60,512 dollars and 34 cents".
    static func spokenUSD(_ amount: Decimal, locale: Locale = .autoupdatingCurrent) -> String {
        let cents = amount.rounded(scale: 2, mode: .plain)
        let dollars = cents.rounded(scale: 0, mode: .down)
        let remainder = ((cents - dollars) * 100).rounded(scale: 0, mode: .plain)
        let dollarText = dollars.formatted(.number.locale(locale).precision(.fractionLength(0)))
        let centText = remainder.formatted(.number.locale(locale).precision(.fractionLength(0)))
        return String(localized: "\(dollarText) dollars and \(centText) cents")
    }
}

/// Parses amounts typed by the user. Accepts the locale's grouping and decimal separators, and
/// both `,` and `.` as the decimal separator.
enum AmountParser {
    static func parse(_ text: String, locale: Locale = .autoupdatingCurrent) -> Decimal? {
        var cleaned = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
        guard !cleaned.isEmpty else { return nil }

        let decimalSeparator = locale.decimalSeparator ?? "."
        let groupingSeparator = locale.groupingSeparator ?? ","
        let separators = cleaned.filter { $0 == "." || $0 == "," }
        if separators.count > 1 || separators.first.map(String.init) == decimalSeparator {
            // Several separators, or the locale's own decimal mark: drop grouping first.
            if groupingSeparator != decimalSeparator {
                cleaned = cleaned.replacingOccurrences(of: groupingSeparator, with: "")
            }
            cleaned = cleaned.replacingOccurrences(of: decimalSeparator, with: ".")
        } else {
            // One foreign separator: treat it as the decimal mark ("12,5" in an en_US keyboard).
            cleaned = cleaned.replacingOccurrences(of: ",", with: ".")
        }
        guard let value = Decimal(apiString: cleaned), value >= 0 else { return nil }
        return value
    }
}
