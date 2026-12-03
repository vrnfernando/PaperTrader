import XCTest

final class LaunchSmokeUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchInUITestModeShowsRootViewWithMockData() {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-ResetState"]
        app.launch()

        XCTAssertTrue(app.staticTexts["root.environment"].waitForExistence(timeout: 5))
    }
}
