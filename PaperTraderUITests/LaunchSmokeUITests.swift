import XCTest

final class LaunchSmokeUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchInUITestModeShowsTheMarketWithMockData() {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-ResetState"]
        app.launch()

        XCTAssertTrue(app.staticTexts["market.price"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["market.tradeButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons.count >= 4)
    }
}
