import XCTest
@testable import PaperTrader

final class ValueObjectTests: XCTestCase {
    // MARK: Decimal precision

    func testDecimalArithmeticIsExact() throws {
        XCTAssertEqual(try dec("0.1") + dec("0.2"), try dec("0.3"))
        XCTAssertEqual(try dec("0.1") * 3, try dec("0.3"))
    }

    func testFloorToStepRoundsDown() throws {
        let step = try dec("0.00001")

        XCTAssertEqual(try dec("0.0041299").floored(toMultipleOf: step), try dec("0.00412"))
        XCTAssertEqual(try dec("0.00412").floored(toMultipleOf: step), try dec("0.00412"))
        XCTAssertEqual(try dec("0.000009").floored(toMultipleOf: step), 0)
    }

    func testFloorWithNonPositiveStepReturnsValue() throws {
        XCTAssertEqual(try dec("1.23456").floored(toMultipleOf: 0), try dec("1.23456"))
    }

    // MARK: Money

    func testMoneyRoundsHalfUpToCents() throws {
        XCTAssertEqual(try usd("1.005").roundedToCents, try usd("1.01"))
        XCTAssertEqual(try usd("1.004999").roundedToCents, try usd("1.00"))
        XCTAssertEqual(try usd("2.675").roundedToCents, try usd("2.68"))
        XCTAssertEqual(try usd("-1.005").roundedToCents, try usd("-1.01"))
    }

    func testMoneyKeepsFullPrecision() throws {
        let total = try usd("302.5617") + usd("0.0000001")

        XCTAssertEqual(total.amount, try dec("302.5617001"))
    }

    func testMoneyArithmetic() throws {
        var balance = try usd("100")
        balance += try usd("25.50")
        balance -= try usd("0.50")

        XCTAssertEqual(balance, try usd("125"))
        XCTAssertEqual(-balance, try usd("-125"))
        XCTAssertEqual(try usd("200") * dec("0.001"), try usd("0.2"))
        XCTAssertTrue(try usd("-0.01").isNegative)
        XCTAssertFalse(Money.zero.isNegative)
    }

    // MARK: BTCAmount

    func testBTCAmountRejectsNegative() throws {
        XCTAssertNil(BTCAmount(try dec("-0.00000001")))
        XCTAssertEqual(BTCAmount(0), .zero)
    }

    func testBTCAmountTruncatesBeyondOneSatoshi() throws {
        XCTAssertEqual(try btc("0.123456789").value, try dec("0.12345678"))
    }

    func testBTCAmountFloorsToStep() throws {
        XCTAssertEqual(try btc("0.0041299").floored(toStep: dec("0.00001")), try btc("0.00412"))
    }

    func testBTCAmountSubtractionNeverGoesNegative() throws {
        XCTAssertEqual(try btc("0.5").subtracting(btc("0.2")), try btc("0.3"))
        XCTAssertEqual(try btc("0.5").subtracting(btc("0.5")), .zero)
        XCTAssertNil(try btc("0.5").subtracting(btc("0.50000001")))
    }

    // MARK: Price

    func testPriceMustBePositive() throws {
        XCTAssertNil(Price(0))
        XCTAssertNil(Price(try dec("-1")))
        XCTAssertNotNil(Price(try dec("0.01")))
    }

    func testPriceTimesQuantityIsExact() throws {
        XCTAssertEqual(try price("60512.34") * btc("0.00412"), try usd("249.3108408"))
        XCTAssertEqual(try btc("0.00412") * price("60512.34"), try usd("249.3108408"))
    }

    // MARK: Wallet and config

    func testInitialWalletIsTenThousandDollarsAndNoBitcoin() {
        XCTAssertEqual(Wallet.initial.usd, Money(10_000))
        XCTAssertEqual(Wallet.initial.btc, .zero)
    }

    func testWalletRejectsNegativeUSD() throws {
        XCTAssertNil(Wallet(usd: try usd("-0.01"), btc: .zero))
        XCTAssertNotNil(Wallet(usd: .zero, btc: .zero))
    }

    func testWalletTotalValue() throws {
        let value = try wallet(usd: "100", btc: "0.5").totalValue(at: price("60000"))

        XCTAssertEqual(value, try usd("30100"))
    }

    func testTradingConfigValidation() throws {
        XCTAssertNil(TradingConfig(feeRate: try dec("-0.001"), maxQuoteAge: .seconds(5)))
        XCTAssertNil(TradingConfig(feeRate: 1, maxQuoteAge: .seconds(5)))
        XCTAssertNil(TradingConfig(feeRate: 0, maxQuoteAge: .zero))
        XCTAssertNotNil(TradingConfig(feeRate: try dec("0.001"), maxQuoteAge: .seconds(5)))
    }

    func testStandardTradingConfig() {
        XCTAssertEqual(TradingConfig.standard.feeRate, 0)
        XCTAssertEqual(TradingConfig.standard.maxQuoteAge, .seconds(5))
        XCTAssertEqual(TradingConfig.standard.initialCapital, Money(10_000))
    }

    // MARK: Symbol rules and sizing

    func testSymbolRulesRoundQuantity() throws {
        let rules = try TestData.btcusdtRules()

        XCTAssertEqual(rules.roundQuantity(try dec("0.0166666")), try btc("0.01666"))
        XCTAssertEqual(rules.roundQuantity(try dec("-1")), .zero)
    }

    func testOrderSizingForBuyUsesShareOfUSD() throws {
        let rules = try TestData.btcusdtRules()
        let funds = try wallet(usd: "10000", btc: "0")

        XCTAssertEqual(OrderSizing.input(for: .quarter, side: .buy, wallet: funds, rules: rules), .usd(try usd("2500")))
        XCTAssertEqual(OrderSizing.input(for: .max, side: .buy, wallet: funds, rules: rules), .usd(try usd("10000")))
    }

    func testOrderSizingForSellRoundsDownToStep() throws {
        let rules = try TestData.btcusdtRules()
        let holdings = try wallet(usd: "0", btc: "0.00333")

        XCTAssertEqual(OrderSizing.input(for: .half, side: .sell, wallet: holdings, rules: rules), .btc(try btc("0.00166")))
        XCTAssertEqual(
            OrderSizing.input(for: .threeQuarters, side: .sell, wallet: holdings, rules: rules),
            .btc(try btc("0.00249"))
        )
        XCTAssertEqual(OrderSizing.input(for: .max, side: .sell, wallet: holdings, rules: rules), .btc(try btc("0.00333")))
    }

    func testPriceQuoteAge() throws {
        let quote = PriceQuote(price: try price("1"), tradeId: 1, receivedAt: .seconds(10))

        XCTAssertEqual(quote.age(atUptime: .seconds(13)), .seconds(3))
    }

    func testPriceTickBuildsQuoteFromItsTrade() throws {
        let tick = PriceTick(
            price: try price("60512.34"),
            quantity: try btc("0.002"),
            tradeId: 42,
            tradeTime: TestData.referenceDate,
            receivedAt: .seconds(7)
        )

        XCTAssertEqual(tick.quote, PriceQuote(price: try price("60512.34"), tradeId: 42, receivedAt: .seconds(7)))
    }

    func testCandleIntervalsUseBinanceCodes() {
        XCTAssertEqual(CandleInterval.allCases.map(\.rawValue), ["1m", "5m", "15m", "1h", "4h", "1d"])
        XCTAssertEqual(CandleInterval.oneMinute.duration, .seconds(60))
        XCTAssertEqual(CandleInterval.fiveMinutes.duration, .seconds(300))
        XCTAssertEqual(CandleInterval.fifteenMinutes.duration, .seconds(900))
        XCTAssertEqual(CandleInterval.oneHour.duration, .seconds(3_600))
        XCTAssertEqual(CandleInterval.fourHours.duration, .seconds(14_400))
        XCTAssertEqual(CandleInterval.oneDay.duration, .seconds(86_400))
    }
}
