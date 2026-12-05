import XCTest

/// Drives the app through accessibility identifiers only, never visible text, so the tests
/// survive copy changes and localization.
@MainActor
struct PaperTraderScreens {
    enum Tab: Int {
        case market = 0
        case portfolio = 1
        case history = 2
        case settings = 3
    }

    let app: XCUIApplication

    /// Launches into the Mock environment with fixed US English formatting. `reset` wipes the
    /// wallet and history first.
    static func launch(reset: Bool = true, extraArguments: [String] = []) -> PaperTraderScreens {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (reset ? ["-ResetState"] : [])
            + extraArguments
        app.launch()
        return PaperTraderScreens(app: app)
    }

    // MARK: Elements

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func button(_ identifier: String) -> XCUIElement {
        app.buttons.matching(identifier: identifier).firstMatch
    }

    /// The accessibility value (e.g. "$10,000.00") of the element with `identifier`.
    func value(of identifier: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        let target = element(identifier)
        XCTAssertTrue(target.waitForExistence(timeout: 10), "Missing \(identifier)", file: file, line: line)
        return target.value as? String ?? ""
    }

    /// Flips a `Toggle`. On some iOS versions the identifier lands on a container around the switch.
    func flipSwitch(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = app.switches.matching(identifier: identifier).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "Missing \(identifier)", file: file, line: line)
        let inner = toggle.switches.firstMatch
        if inner.exists {
            inner.tap()
        } else {
            toggle.tap()
        }
    }

    // MARK: Navigation

    func open(_ tab: Tab) {
        app.tabBars.buttons.element(boundBy: tab.rawValue).tap()
    }

    // MARK: Trading

    func openTradeSheet(file: StaticString = #filePath, line: UInt = #line) {
        open(.market)
        let trade = button("market.tradeButton")
        XCTAssertTrue(trade.waitForExistence(timeout: 10), file: file, line: line)
        trade.tap()
        XCTAssertTrue(element("trade.amount").waitForExistence(timeout: 5), file: file, line: line)
    }

    func selectSell() {
        app.segmentedControls.matching(identifier: "trade.side").firstMatch.buttons.element(boundBy: 1).tap()
    }

    func enterAmount(_ text: String) {
        let field = element("trade.amount")
        field.tap()
        field.typeText(text)
    }

    /// Reviews and confirms the order, then waits for the success toast.
    func reviewAndConfirm(file: StaticString = #filePath, line: UInt = #line) {
        let review = button("trade.review")
        XCTAssertTrue(waitUntilEnabled(review), "Review stayed disabled", file: file, line: line)
        review.tap()
        let confirm = button("trade.confirm")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), file: file, line: line)
        confirm.tap()
        XCTAssertTrue(element("toast").waitForExistence(timeout: 10), "No success toast", file: file, line: line)
    }

    func closeTradeSheet() {
        button("trade.close").tap()
        _ = element("trade.amount").waitForNonExistence(timeout: 5)
    }

    // MARK: Waiting

    func waitUntilEnabled(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate(format: "exists == true AND isEnabled == true")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    func waitForValue(
        of identifier: String,
        toSatisfy condition: @escaping (String) -> Bool,
        timeout: TimeInterval = 10
    ) -> Bool {
        let target = element(identifier)
        let predicate = NSPredicate { object, _ in
            guard let element = object as? XCUIElement, element.exists else { return false }
            return condition(element.value as? String ?? "")
        }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: target)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    // MARK: Settings

    /// Settings → Reset Account → confirm in the dialog.
    func resetAccount(file: StaticString = #filePath, line: UInt = #line) {
        open(.settings)
        let reset = button("settings.reset")
        XCTAssertTrue(reset.waitForExistence(timeout: 5), file: file, line: line)
        reset.tap()
        let confirm = button("settings.confirmReset")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "The confirmation never appeared", file: file, line: line)
        confirm.tap()
    }

    /// Number of trades listed on the History tab.
    func historyRowCount() -> Int {
        app.descendants(matching: .any).matching(identifier: "history.row").count
    }
}

/// "$9,000.37" → 9000.37; "0.01666 BTC" → 0.01666.
func amount(_ text: String) -> Double? {
    let cleaned = text.replacingOccurrences(of: "$", with: "")
        .replacingOccurrences(of: ",", with: "")
        .replacingOccurrences(of: "BTC", with: "")
        .trimmingCharacters(in: .whitespaces)
    return Double(cleaned)
}
