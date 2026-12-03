import XCTest
@testable import PaperTrader

final class PortfolioTests: XCTestCase {
    func testLiveValuation() throws {
        let portfolio = try makePortfolio(usd: "9000.4", btc: "0.01666", valuation: .live(try price("61000")))

        XCTAssertFalse(portfolio.isEstimate)
        XCTAssertEqual(portfolio.btcValue, try usd("1016.26"))
        XCTAssertEqual(portfolio.totalValue, try usd("10016.66"))
        XCTAssertEqual(portfolio.totalPnL, try usd("16.66"))
        XCTAssertEqual(portfolio.totalPnLPercent, try dec("0.1666"))
    }

    func testLossIsNegative() throws {
        let portfolio = try makePortfolio(usd: "5000", btc: "0.1", valuation: .live(try price("45000")))

        XCTAssertEqual(portfolio.totalPnL, try usd("-500"))
        XCTAssertEqual(portfolio.totalPnLPercent, -5)
    }

    func testLastKnownValuationIsAnEstimate() throws {
        let asOf = TestData.referenceDate
        let portfolio = try makePortfolio(usd: "0", btc: "1", valuation: .lastKnown(try price("60000"), asOf: asOf))

        XCTAssertTrue(portfolio.isEstimate)
        XCTAssertEqual(portfolio.totalValue, try usd("60000"))
    }

    func testNoPriceMeansNoValueWhileHoldingBTC() throws {
        let portfolio = try makePortfolio(usd: "100", btc: "0.1", valuation: .unavailable)

        XCTAssertTrue(portfolio.isEstimate)
        XCTAssertNil(portfolio.totalValue)
        XCTAssertNil(portfolio.totalPnL)
        XCTAssertNil(portfolio.unrealizedPnL)
    }

    func testNoPriceIsFineWithoutBTC() throws {
        let portfolio = try makePortfolio(usd: "10000", btc: "0", valuation: .unavailable)

        XCTAssertEqual(portfolio.totalValue, try usd("10000"))
        XCTAssertEqual(portfolio.totalPnL, .zero)
        XCTAssertEqual(portfolio.unrealizedPnL, .zero)
    }

    func testUnrealizedPnLUsesCostBasis() throws {
        let trades = [try TestData.trade(.buy, quantity: "0.1", at: "50000", secondsAfterReference: 1)]
        let portfolio = Portfolio(
            wallet: try wallet(usd: "5000", btc: "0.1"),
            costBasis: CostBasis(trades: trades),
            valuation: .live(try price("55000")),
            initialCapital: Money(10_000)
        )

        XCTAssertEqual(portfolio.averageCost, try price("50000"))
        XCTAssertEqual(portfolio.unrealizedPnL, try usd("500"))
        XCTAssertEqual(portfolio.realizedPnL, .zero)
    }

    func testSnapshotTotalValue() throws {
        let snapshot = PortfolioSnapshot(
            wallet: try wallet(usd: "100", btc: "0.5"),
            price: try price("60000"),
            takenAt: TestData.referenceDate
        )

        XCTAssertEqual(snapshot.totalValue, try usd("30100"))
    }

    private func makePortfolio(usd usdText: String, btc btcText: String, valuation: Portfolio.Valuation) throws -> Portfolio {
        Portfolio(
            wallet: try wallet(usd: usdText, btc: btcText),
            costBasis: CostBasis(),
            valuation: valuation,
            initialCapital: Money(10_000)
        )
    }
}
