import XCTest

/// End-to-end flows on the Mock environment (`-UITestMode` forces it). No network is used.
final class TradingFlowUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchShowsTenThousandDollarsAndAChart() {
        let screens = PaperTraderScreens.launch()

        XCTAssertTrue(screens.element("market.chart").waitForExistence(timeout: 15), "The chart never loaded")
        XCTAssertTrue(screens.element("market.price").exists)

        screens.open(.portfolio)
        XCTAssertEqual(screens.value(of: "portfolio.usd"), "$10,000.00")
        XCTAssertEqual(amount(screens.value(of: "portfolio.btc")), 0)
    }

    @MainActor
    func testBuyingOneThousandDollarsUpdatesBalancesAndAddsOneHistoryRow() {
        let screens = PaperTraderScreens.launch()
        screens.open(.history)
        XCTAssertTrue(screens.element("history.empty").waitForExistence(timeout: 5))

        screens.openTradeSheet()
        screens.enterAmount("1000")
        screens.reviewAndConfirm()
        screens.closeTradeSheet()

        screens.open(.portfolio)
        XCTAssertTrue(screens.waitForValue(of: "portfolio.usd") { $0 != "$10,000.00" })
        let usd = amount(screens.value(of: "portfolio.usd")) ?? 0
        let btc = amount(screens.value(of: "portfolio.btc")) ?? 0
        XCTAssertTrue((9_000..<9_001).contains(usd), "USD after a $1,000 buy was \(usd)")
        XCTAssertGreaterThan(btc, 0)

        screens.open(.history)
        XCTAssertTrue(screens.element("history.row").waitForExistence(timeout: 5))
        XCTAssertEqual(screens.historyRowCount(), 1)
    }

    @MainActor
    func testSellingMaxReturnsBTCToZero() {
        let screens = PaperTraderScreens.launch()
        screens.openTradeSheet()
        screens.enterAmount("1000")
        screens.reviewAndConfirm()

        screens.selectSell()
        screens.button("trade.chip.max").tap()
        screens.reviewAndConfirm()
        screens.closeTradeSheet()

        screens.open(.portfolio)
        XCTAssertTrue(screens.waitForValue(of: "portfolio.btc") { amount($0) == 0 }, screens.value(of: "portfolio.btc"))
        screens.open(.history)
        XCTAssertTrue(screens.element("history.row").waitForExistence(timeout: 5))
        XCTAssertEqual(screens.historyRowCount(), 2)
    }

    @MainActor
    func testOfflineBannerAppearsWhenTheStreamDropsAndTradingPauses() {
        let screens = PaperTraderScreens.launch()
        XCTAssertTrue(screens.element("market.price").waitForExistence(timeout: 10))
        XCTAssertFalse(screens.element("market.offlineBanner").exists)

        screens.open(.settings)
        screens.flipSwitch("settings.simulateDrop")

        screens.open(.market)
        XCTAssertTrue(screens.element("market.offlineBanner").waitForExistence(timeout: 5))

        screens.openTradeSheet()
        XCTAssertTrue(screens.element("trade.pausedBanner").waitForExistence(timeout: 5))
        XCTAssertFalse(screens.button("trade.review").isEnabled)
        screens.closeTradeSheet()

        // Restoring the feed clears the banner.
        screens.open(.settings)
        screens.flipSwitch("settings.simulateDrop")
        screens.open(.market)
        XCTAssertTrue(screens.element("market.offlineBanner").waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testRelaunchKeepsBalancesAndHistory() {
        let first = PaperTraderScreens.launch()
        first.openTradeSheet()
        first.enterAmount("1000")
        first.reviewAndConfirm()
        first.closeTradeSheet()
        first.open(.portfolio)
        XCTAssertTrue(first.waitForValue(of: "portfolio.usd") { $0 != "$10,000.00" })
        let usdBefore = first.value(of: "portfolio.usd")
        let btcBefore = first.value(of: "portfolio.btc")
        first.app.terminate()

        let second = PaperTraderScreens.launch(reset: false)
        second.open(.portfolio)
        XCTAssertTrue(second.waitForValue(of: "portfolio.usd") { $0 == usdBefore }, second.value(of: "portfolio.usd"))
        XCTAssertEqual(second.value(of: "portfolio.btc"), btcBefore)
        second.open(.history)
        XCTAssertTrue(second.element("history.row").waitForExistence(timeout: 5))
        XCTAssertEqual(second.historyRowCount(), 1)
    }

    @MainActor
    func testResetAccountRestoresTenThousandDollarsAndClearsHistory() {
        let screens = PaperTraderScreens.launch()
        screens.openTradeSheet()
        screens.enterAmount("1000")
        screens.reviewAndConfirm()
        screens.closeTradeSheet()
        screens.open(.portfolio)
        XCTAssertTrue(screens.waitForValue(of: "portfolio.usd") { $0 != "$10,000.00" })

        screens.resetAccount()

        screens.open(.portfolio)
        XCTAssertTrue(screens.waitForValue(of: "portfolio.usd") { $0 == "$10,000.00" }, screens.value(of: "portfolio.usd"))
        XCTAssertEqual(amount(screens.value(of: "portfolio.btc")), 0)
        screens.open(.history)
        XCTAssertTrue(screens.element("history.empty").waitForExistence(timeout: 5), "History wasn't cleared")
        XCTAssertEqual(screens.historyRowCount(), 0)
    }
}
