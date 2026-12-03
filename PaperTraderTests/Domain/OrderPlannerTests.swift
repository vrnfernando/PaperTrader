import XCTest
@testable import PaperTrader

final class OrderPlannerTests: XCTestCase {
    // swiftlint:disable:next implicitly_unwrapped_optional
    private var rules: SymbolRules!
    private let now = TestData.referenceDate
    private let uptime = Duration.seconds(1_000)

    override func setUpWithError() throws {
        try super.setUpWithError()
        rules = try TestData.btcusdtRules()
    }

    // MARK: Happy paths

    func testBuyWithUSDAmountRoundsQuantityDownToStep() throws {
        let plan = try planner().plan(request(.buy, .usd(try usd("1000")), at: "60000"), wallet: .initial, context: context())

        XCTAssertEqual(plan.trade.btcQuantity, try btc("0.01666"))
        XCTAssertEqual(plan.trade.usdNotional, try usd("999.6"))
        XCTAssertEqual(plan.trade.fee, .zero)
        XCTAssertEqual(plan.resultingWallet, try wallet(usd: "9000.4", btc: "0.01666"))
    }

    func testBuyByBTCQuantityExecutesAtExactQuotePrice() throws {
        let order = try request(.buy, .btc(try btc("0.005")), at: "60512.34", tradeId: 77)
        let plan = try planner().plan(order, wallet: .initial, context: context())

        XCTAssertEqual(plan.trade.price, try price("60512.34"))
        XCTAssertEqual(plan.trade.usdNotional, try usd("302.5617"))
        XCTAssertEqual(plan.trade.priceSourceTradeId, 77)
        XCTAssertEqual(plan.trade.clientOrderId, order.clientOrderId)
        XCTAssertEqual(plan.trade.executedAt, now)
        XCTAssertEqual(plan.trade.side, .buy)
        XCTAssertEqual(plan.resultingWallet, try wallet(usd: "9697.4383", btc: "0.005"))
        XCTAssertEqual(plan.trade.usdBalanceAfter, plan.resultingWallet.usd)
        XCTAssertEqual(plan.trade.btcBalanceAfter, plan.resultingWallet.btc)
    }

    func testSellMaxLeavesExactlyZeroBTC() throws {
        let holdings = try wallet(usd: "0", btc: "0.01666")
        let input = OrderSizing.input(for: .max, side: .sell, wallet: holdings, rules: rules)

        let plan = try planner().plan(request(.sell, input, at: "61000"), wallet: holdings, context: context())

        XCTAssertEqual(plan.resultingWallet.btc, .zero)
        XCTAssertTrue(plan.resultingWallet.btc.isZero)
        XCTAssertEqual(plan.resultingWallet.usd, try usd("1016.26"))
    }

    func testSellByUSDAmountSellsQuantityWorthThatMuch() throws {
        let holdings = try wallet(usd: "0", btc: "1")

        let plan = try planner().plan(request(.sell, .usd(try usd("500")), at: "60000"), wallet: holdings, context: context())

        XCTAssertEqual(plan.trade.btcQuantity, try btc("0.00833"))
        XCTAssertEqual(plan.resultingWallet.usd, try usd("499.8"))
    }

    func testBuyMaxSpendsAllButLessThanOneStep() throws {
        let funds = try wallet(usd: "10000", btc: "0")
        let input = OrderSizing.input(for: .max, side: .buy, wallet: funds, rules: rules)
        let quote = try price("60512.34")

        let plan = try planner().plan(request(.buy, input, at: "60512.34"), wallet: funds, context: context())

        XCTAssertFalse(plan.resultingWallet.usd.isNegative)
        XCTAssertLessThan(plan.resultingWallet.usd, quote * rules.minQuantity)
    }

    // MARK: Fees

    func testBuyFeeFitsInsideSpendAndIsChargedInUSD() throws {
        let order = try request(.buy, .usd(try usd("1000")), at: "60000")
        let plan = try planner(feeRate: "0.001").plan(order, wallet: .initial, context: context())

        XCTAssertEqual(plan.trade.btcQuantity, try btc("0.01665"))
        XCTAssertEqual(plan.trade.usdNotional, try usd("999"))
        XCTAssertEqual(plan.trade.fee, try usd("0.999"))
        XCTAssertEqual(plan.resultingWallet.usd, try usd("9000.001"))
    }

    func testSellFeeIsDeductedFromProceeds() throws {
        let holdings = try wallet(usd: "0", btc: "0.1")

        let order = try request(.sell, .btc(try btc("0.1")), at: "60000")
        let plan = try planner(feeRate: "0.001").plan(order, wallet: holdings, context: context())

        XCTAssertEqual(plan.trade.fee, try usd("6"))
        XCTAssertEqual(plan.resultingWallet.usd, try usd("5994"))
    }

    func testValueIsConservedApartFromFees() throws {
        let start = try wallet(usd: "10000", btc: "0.3")
        let orders: [(OrderSide, OrderInput)] = [
            (.buy, .usd(try usd("1234.56"))),
            (.buy, .btc(try btc("0.04321"))),
            (.sell, .btc(try btc("0.25"))),
            (.sell, .usd(try usd("777.77")))
        ]

        for (side, input) in orders {
            let quotePrice = try price("60512.34")
            let plan = try planner(feeRate: "0.001").plan(request(side, input, at: "60512.34"), wallet: start, context: context())

            XCTAssertEqual(
                start.totalValue(at: quotePrice),
                plan.resultingWallet.totalValue(at: quotePrice) + plan.trade.fee,
                "\(side) \(input)"
            )
        }
    }

    // MARK: Rejections, in validation order

    func testStaleQuoteIsRejected() throws {
        let order = try request(.buy, .usd(try usd("100")), at: "60000", receivedAt: uptime - .seconds(6))

        assertRejects(try planner(), order, context: context(), with: .stalePrice(age: .seconds(6)))
    }

    func testQuoteExactlyAtMaxAgeIsAccepted() throws {
        let order = try request(.buy, .usd(try usd("100")), at: "60000", receivedAt: uptime - .seconds(5))

        XCTAssertNoThrow(try planner().plan(order, wallet: .initial, context: context()))
    }

    func testQuoteFromTheFutureIsRejectedAsStale() throws {
        let order = try request(.buy, .usd(try usd("100")), at: "60000", receivedAt: uptime + .seconds(1))

        assertRejects(try planner(), order, context: context(), with: .stalePrice(age: .seconds(-1)))
    }

    func testDisconnectedStreamIsRejected() throws {
        let order = try request(.buy, .usd(try usd("100")), at: "60000")

        assertRejects(try planner(), order, context: context(connected: false), with: .streamDisconnected)
    }

    func testStalenessIsCheckedBeforeConnection() throws {
        let order = try request(.buy, .usd(try usd("100")), at: "60000", receivedAt: uptime - .seconds(30))

        assertRejects(try planner(), order, context: context(connected: false), with: .stalePrice(age: .seconds(30)))
    }

    func testZeroAmountIsRejected() throws {
        assertRejects(try planner(), try request(.buy, .usd(.zero), at: "60000"), context: context(), with: .invalidAmount)
        assertRejects(try planner(), try request(.sell, .btc(.zero), at: "60000"), context: context(), with: .invalidAmount)
    }

    func testQuantityRoundingToZeroIsBelowMinimum() throws {
        let order = try request(.buy, .btc(try btc("0.000009")), at: "60000")

        assertRejects(try planner(), order, context: context(), with: .quantityBelowMinimum(minimum: try btc("0.00001")))
    }

    func testQuantityBelowMinQtyAfterRoundingIsRejected() throws {
        rules = try SymbolRules(
            symbol: "BTCUSDT",
            tickSize: dec("0.01"),
            minQuantity: btc("0.001"),
            maxQuantity: btc("9000"),
            stepSize: dec("0.0001"),
            minNotional: usd("5"),
            maxNotional: nil
        )
        let order = try request(.buy, .btc(try btc("0.00109")), at: "60000")

        XCTAssertNoThrow(try planner().plan(order, wallet: .initial, context: context()))
        assertRejects(
            try planner(),
            try request(.buy, .btc(try btc("0.00099")), at: "60000"),
            context: context(),
            with: .quantityBelowMinimum(minimum: try btc("0.001"))
        )
    }

    func testQuantityAboveMaxQtyIsRejected() throws {
        let order = try request(.buy, .btc(try btc("9000.00001")), at: "1")

        assertRejects(try planner(), order, context: context(), with: .quantityAboveMaximum(maximum: try btc("9000")))
    }

    func testNotionalBelowMinimumIsRejected() throws {
        let order = try request(.buy, .usd(try usd("4")), at: "60000")

        assertRejects(try planner(), order, context: context(), with: .notionalBelowMinimum(minimum: try usd("5")))
    }

    func testNotionalAboveMaximumIsRejected() throws {
        let order = try request(.buy, .btc(try btc("200")), at: "60000")

        assertRejects(try planner(), order, context: context(), with: .notionalAboveMaximum(maximum: try usd("9000000")))
    }

    func testInsufficientUSDIsRejected() throws {
        let order = try request(.buy, .btc(try btc("1")), at: "60000")

        assertRejects(
            try planner(),
            order,
            context: context(),
            with: .insufficientUSD(required: try usd("60000"), available: try usd("10000"))
        )
    }

    func testInsufficientUSDIncludesFee() throws {
        let funds = try wallet(usd: "600", btc: "0")
        let order = try request(.buy, .btc(try btc("0.01")), at: "60000")

        XCTAssertNoThrow(try planner().plan(order, wallet: funds, context: context()))
        assertRejects(
            try planner(feeRate: "0.001"),
            order,
            wallet: funds,
            context: context(),
            with: .insufficientUSD(required: try usd("600.6"), available: try usd("600"))
        )
    }

    func testInsufficientBTCIsRejected() throws {
        let holdings = try wallet(usd: "0", btc: "0.05")
        let order = try request(.sell, .btc(try btc("0.1")), at: "60000")

        assertRejects(
            try planner(),
            order,
            wallet: holdings,
            context: context(),
            with: .insufficientBTC(required: try btc("0.1"), available: try btc("0.05"))
        )
    }

    // MARK: Helpers

    private func planner(feeRate: String = "0") throws -> OrderPlanner {
        let config = try XCTUnwrap(TradingConfig(feeRate: try dec(feeRate), maxQuoteAge: .seconds(5)))
        return OrderPlanner(rules: rules, config: config)
    }

    private func context(connected: Bool = true) -> MarketContext {
        MarketContext(isStreamConnected: connected, uptime: uptime, now: now)
    }

    private func request(
        _ side: OrderSide,
        _ input: OrderInput,
        at priceText: String,
        tradeId: Int64 = 1,
        receivedAt: Duration? = nil
    ) throws -> OrderRequest {
        let quote = PriceQuote(price: try price(priceText), tradeId: tradeId, receivedAt: receivedAt ?? uptime - .seconds(1))
        return OrderRequest(clientOrderId: UUID(), side: side, input: input, quote: quote)
    }

    private func assertRejects(
        _ planner: @autoclosure () throws -> OrderPlanner,
        _ request: OrderRequest,
        wallet: Wallet = .initial,
        context: MarketContext,
        with expected: TradingError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try planner().plan(request, wallet: wallet, context: context), file: file, line: line) { error in
            XCTAssertEqual(error as? TradingError, expected, file: file, line: line)
        }
    }
}
