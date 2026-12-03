import XCTest
@testable import PaperTrader

final class CostBasisTests: XCTestCase {
    func testEmptyLedgerHasNoCost() {
        let basis = CostBasis()

        XCTAssertEqual(basis.quantity, .zero)
        XCTAssertEqual(basis.totalCost, .zero)
        XCTAssertEqual(basis.realizedPnL, .zero)
        XCTAssertNil(basis.averageCost)
    }

    func testBuyBuySellUsesAverageCost() throws {
        let basis = CostBasis(trades: [
            try TestData.trade(.buy, quantity: "1", at: "100", secondsAfterReference: 1),
            try TestData.trade(.buy, quantity: "1", at: "200", secondsAfterReference: 2),
            try TestData.trade(.sell, quantity: "1", at: "300", secondsAfterReference: 3)
        ])

        XCTAssertEqual(basis.quantity, try btc("1"))
        XCTAssertEqual(basis.averageCost, try price("150"))
        XCTAssertEqual(basis.totalCost, try usd("150"))
        XCTAssertEqual(basis.realizedPnL, try usd("150"))
    }

    func testAverageCostAfterUnevenBuys() throws {
        let basis = CostBasis(trades: [
            try TestData.trade(.buy, quantity: "0.3", at: "60000", secondsAfterReference: 1),
            try TestData.trade(.buy, quantity: "0.1", at: "64000", secondsAfterReference: 2)
        ])

        XCTAssertEqual(basis.averageCost, try price("61000"))
    }

    func testPartialSellsKeepAverageCost() throws {
        let basis = CostBasis(trades: [
            try TestData.trade(.buy, quantity: "0.4", at: "50000", secondsAfterReference: 1),
            try TestData.trade(.sell, quantity: "0.1", at: "40000", secondsAfterReference: 2),
            try TestData.trade(.sell, quantity: "0.1", at: "70000", secondsAfterReference: 3)
        ])

        XCTAssertEqual(basis.averageCost, try price("50000"))
        XCTAssertEqual(basis.quantity, try btc("0.2"))
        // -1,000 on the first sell, +2,000 on the second.
        XCTAssertEqual(basis.realizedPnL, try usd("1000"))
    }

    func testFeesRaiseCostAndReduceRealizedPnL() throws {
        let basis = CostBasis(trades: [
            try TestData.trade(.buy, quantity: "1", at: "100", fee: "1", secondsAfterReference: 1),
            try TestData.trade(.sell, quantity: "0.5", at: "120", fee: "0.5", secondsAfterReference: 2)
        ])

        XCTAssertEqual(basis.averageCost, try price("101"))
        // Proceeds 60 − fee 0.5 − cost 50.5.
        XCTAssertEqual(basis.realizedPnL, try usd("9"))
        XCTAssertEqual(basis.totalCost, try usd("50.5"))
    }

    func testSellingEverythingClearsCost() throws {
        let basis = CostBasis(trades: [
            try TestData.trade(.buy, quantity: "0.3", at: "100", secondsAfterReference: 1),
            try TestData.trade(.buy, quantity: "0.3", at: "200", secondsAfterReference: 2),
            try TestData.trade(.sell, quantity: "0.6", at: "300", secondsAfterReference: 3)
        ])

        XCTAssertEqual(basis.quantity, .zero)
        XCTAssertEqual(basis.totalCost, .zero)
        XCTAssertNil(basis.averageCost)
        XCTAssertEqual(basis.realizedPnL, try usd("90"))
    }

    func testTradesAreReplayedInExecutionOrder() throws {
        let buy = try TestData.trade(.buy, quantity: "1", at: "100", secondsAfterReference: 1)
        let sell = try TestData.trade(.sell, quantity: "1", at: "150", secondsAfterReference: 2)

        XCTAssertEqual(CostBasis(trades: [sell, buy]), CostBasis(trades: [buy, sell]))
        XCTAssertEqual(CostBasis(trades: [sell, buy]).realizedPnL, try usd("50"))
    }

    func testRealizedPlusUnrealizedEqualsTotalPnLOverPlannedTrades() throws {
        let config = try XCTUnwrap(TradingConfig(feeRate: try dec("0.001"), maxQuoteAge: .seconds(5)))
        let planner = OrderPlanner(rules: try TestData.btcusdtRules(), config: config)
        let context = MarketContext(isStreamConnected: true, uptime: .seconds(10), now: TestData.referenceDate)
        let orders = [
            PlannedOrder(side: .buy, input: .usd(try usd("2500")), price: try price("60000")),
            PlannedOrder(side: .buy, input: .usd(try usd("1500")), price: try price("58000.5")),
            PlannedOrder(side: .sell, input: .btc(try btc("0.02")), price: try price("63000.25")),
            PlannedOrder(side: .buy, input: .btc(try btc("0.01")), price: try price("61000")),
            PlannedOrder(side: .sell, input: .usd(try usd("900")), price: try price("65000"))
        ]

        var current = Wallet.initial
        var trades: [Trade] = []
        for (offset, order) in orders.enumerated() {
            let quote = PriceQuote(price: order.price, tradeId: Int64(offset), receivedAt: .seconds(9))
            let plan = try planner.plan(
                OrderRequest(clientOrderId: UUID(), side: order.side, input: order.input, quote: quote),
                wallet: current,
                context: MarketContext(
                    isStreamConnected: true,
                    uptime: context.uptime,
                    now: context.now.addingTimeInterval(TimeInterval(offset))
                )
            )
            trades.append(plan.trade)
            current = plan.resultingWallet
        }

        let portfolio = Portfolio(
            wallet: current,
            costBasis: CostBasis(trades: trades),
            valuation: .live(try price("62000")),
            initialCapital: config.initialCapital
        )
        let realizedPlusUnrealized = portfolio.realizedPnL + (try XCTUnwrap(portfolio.unrealizedPnL))

        XCTAssertEqual(portfolio.costBasis.quantity, current.btc)
        XCTAssertEqual(
            realizedPlusUnrealized.amount.rounded(scale: 20, mode: .plain),
            try XCTUnwrap(portfolio.totalPnL).amount.rounded(scale: 20, mode: .plain)
        )
    }
}

private struct PlannedOrder {
    let side: OrderSide
    let input: OrderInput
    let price: Price
}
