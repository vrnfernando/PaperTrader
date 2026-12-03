import XCTest
@testable import PaperTrader

// Builders that parse decimal strings exactly. A Swift float literal assigned to `Decimal`
// goes through `Double` and is imprecise, so tests never use one.

private let posix = Locale(identifier: "en_US_POSIX")

func dec(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> Decimal {
    try XCTUnwrap(Decimal(string: text, locale: posix), "Not a decimal: \(text)", file: file, line: line)
}

func usd(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> Money {
    Money(try dec(text, file: file, line: line))
}

func btc(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> BTCAmount {
    try XCTUnwrap(BTCAmount(try dec(text, file: file, line: line)), file: file, line: line)
}

func price(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> Price {
    try XCTUnwrap(Price(try dec(text, file: file, line: line)), file: file, line: line)
}

func wallet(usd usdText: String, btc btcText: String) throws -> Wallet {
    try XCTUnwrap(Wallet(usd: try usd(usdText), btc: try btc(btcText)))
}

enum TestData {
    static let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)

    /// BTCUSDT filters as published by Binance.
    static func btcusdtRules() throws -> SymbolRules {
        SymbolRules(
            symbol: "BTCUSDT",
            tickSize: try dec("0.01"),
            minQuantity: try btc("0.00001"),
            maxQuantity: try btc("9000"),
            stepSize: try dec("0.00001"),
            minNotional: try usd("5"),
            maxNotional: try usd("9000000")
        )
    }

    static func candle(
        minute: Int,
        close closeText: String = "100",
        interval: CandleInterval = .oneMinute,
        isClosed: Bool = true
    ) throws -> Candle {
        let open = referenceDate.addingTimeInterval(TimeInterval(minute * 60))
        let close = try price(closeText)
        return Candle(
            interval: interval,
            openTime: open,
            closeTime: Date(millisecondsSince1970: open.millisecondsSince1970 + 59_999),
            open: close,
            high: close,
            low: close,
            close: close,
            volume: try btc("1.5"),
            isClosed: isClosed
        )
    }

    static func trade(
        _ side: OrderSide,
        quantity quantityText: String,
        at priceText: String,
        fee feeText: String = "0",
        secondsAfterReference seconds: Int
    ) throws -> Trade {
        let quantity = try btc(quantityText)
        let tradePrice = try price(priceText)
        return Trade(
            id: UUID(),
            clientOrderId: UUID(),
            side: side,
            price: tradePrice,
            btcQuantity: quantity,
            usdNotional: tradePrice * quantity,
            fee: try usd(feeText),
            executedAt: referenceDate.addingTimeInterval(TimeInterval(seconds)),
            priceSourceTradeId: Int64(seconds),
            usdBalanceAfter: .zero,
            btcBalanceAfter: .zero
        )
    }
}
