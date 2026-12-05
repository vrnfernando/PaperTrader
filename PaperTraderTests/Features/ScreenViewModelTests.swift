import XCTest
@testable import PaperTrader

@MainActor
final class PortfolioViewModelTests: XCTestCase {
    func testLoadingThenLoadedThenFailed() async throws {
        let feed = ControlledObservePortfolio()
        let model = PortfolioViewModel(observePortfolio: feed)
        XCTAssertEqual(model.state, .loading)

        let task = Task { await model.run() }
        defer { task.cancel() }
        try await waitUntil("subscribed") { feed.isSubscribed }

        let portfolio = Portfolio(
            wallet: .initial,
            costBasis: CostBasis(),
            valuation: .live(try price("60000")),
            initialCapital: try usd("10000")
        )
        feed.send(portfolio)
        try await waitUntil("loaded") { await model.state == .loaded(portfolio) }

        feed.fail(MockError.notConfigured)
        try await waitUntil("failed") {
            if case .failed = await model.state { return true }
            return false
        }
    }

    func testAllocationIsTheBTCShareOfTotalValue() throws {
        let holdings = try wallet(usd: "5000", btc: "0.1")
        let capital = try usd("10000")
        let live = Portfolio.Valuation.live(try price("50000"))
        let portfolio = Portfolio(wallet: holdings, costBasis: CostBasis(), valuation: live, initialCapital: capital)
        XCTAssertEqual(try XCTUnwrap(portfolio.btcAllocation), 0.5, accuracy: 0.0001)

        let unpriced = Portfolio(wallet: holdings, costBasis: CostBasis(), valuation: .unavailable, initialCapital: capital)
        XCTAssertNil(unpriced.btcAllocation)
    }
}

@MainActor
final class HistoryViewModelTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }

    func testEmptyLedgerShowsEmptyState() async {
        let model = HistoryViewModel(repository: MockPortfolioRepository(), calendar: utc)
        XCTAssertEqual(model.state, .loading)
        await model.reload()
        XCTAssertEqual(model.state, .empty)
        XCTAssertFalse(model.hasMore)
    }

    func testTradesAreGroupedByDayNewestFirst() async throws {
        let repository = MockPortfolioRepository()
        let older = try TestData.trade(.buy, quantity: "0.01", at: "60000", secondsAfterReference: 0)
        let sameDay = try TestData.trade(.sell, quantity: "0.01", at: "61000", secondsAfterReference: 60)
        let nextDay = try TestData.trade(.buy, quantity: "0.02", at: "62000", secondsAfterReference: 86_400)
        repository.state.withLock { $0.trades = [older, sameDay, nextDay] }

        let model = HistoryViewModel(repository: repository, calendar: utc)
        await model.reload()

        guard case .loaded(let sections) = model.state else { return XCTFail("Expected loaded") }
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections[0].trades.map(\.id), [nextDay.id])
        XCTAssertEqual(sections[1].trades.map(\.id), [sameDay.id, older.id])
    }

    func testLoadMoreAppendsTheNextPage() async throws {
        let repository = MockPortfolioRepository()
        let trades = try (0..<(HistoryViewModel.pageSize + 5)).map {
            try TestData.trade(.buy, quantity: "0.001", at: "60000", secondsAfterReference: $0)
        }
        repository.state.withLock { $0.trades = trades }
        let model = HistoryViewModel(repository: repository, calendar: utc)

        await model.reload()
        XCTAssertTrue(model.hasMore)
        XCTAssertEqual(loadedCount(model), HistoryViewModel.pageSize)

        await model.loadMore()
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(loadedCount(model), trades.count)
    }

    func testLoadFailureShowsError() async {
        let repository = MockPortfolioRepository()
        repository.state.withLock { $0.loadError = .notConfigured }
        let model = HistoryViewModel(repository: repository, calendar: utc)
        await model.reload()
        guard case .failed = model.state else { return XCTFail("Expected failure") }
    }

    private func loadedCount(_ model: HistoryViewModel) -> Int {
        guard case .loaded(let sections) = model.state else { return 0 }
        return sections.reduce(0) { $0 + $1.trades.count }
    }
}

@MainActor
final class SettingsViewModelTests: XCTestCase {
    private func makeModel(
        reset: StubResetAccount,
        keychain: MockKeychainStore = MockKeychainStore(),
        authenticator: StubAuthenticator = StubAuthenticator()
    ) -> SettingsViewModel {
        SettingsViewModel(
            resetAccount: reset,
            secureSettings: SecureSettings(keychain: keychain),
            authenticator: authenticator,
            environment: .mock
        )
    }

    func testRequestingAResetOnlyOpensTheConfirmation() {
        let reset = StubResetAccount()
        let model = makeModel(reset: reset)

        model.requestReset()

        XCTAssertTrue(model.isConfirmingReset)
        XCTAssertEqual(reset.callCount, 0, "Nothing is reset until the user confirms")
    }

    /// Regression: tapping the dialog's reset button closes the dialog first, which used to cancel
    /// the reset before `confirmReset()` ran, so nothing happened.
    func testConfirmingResetsEvenAfterTheDialogHasClosed() async {
        let reset = StubResetAccount()
        let model = makeModel(reset: reset)
        model.requestReset()

        model.isConfirmingReset = false // what SwiftUI does as the dialog closes
        await model.confirmReset()

        XCTAssertEqual(reset.callCount, 1)
        XCTAssertFalse(model.isResetting)
        XCTAssertEqual(model.message, String(localized: "Account reset to $10,000.00."))
    }

    func testAResetInFlightIgnoresASecondConfirmation() async throws {
        let reset = PendingResetAccount()
        let model = SettingsViewModel(
            resetAccount: reset,
            secureSettings: SecureSettings(keychain: MockKeychainStore()),
            authenticator: StubAuthenticator(),
            environment: .mock
        )
        model.requestReset()

        let first = Task { await model.confirmReset() }
        try await waitUntil("reset started") { reset.callCount == 1 }
        XCTAssertTrue(model.isResetting)

        await model.confirmReset()
        XCTAssertEqual(reset.callCount, 1, "A second tap while resetting does nothing")

        reset.finish()
        await first.value
        XCTAssertFalse(model.isResetting)
    }

    func testFailedResetShowsAMessage() async {
        let model = makeModel(reset: StubResetAccount(error: .notConfigured))
        model.requestReset()
        await model.confirmReset()
        XCTAssertEqual(model.message, String(localized: "The account couldn't be reset. Please try again."))
    }

    func testTurningOnAppLockNeedsTheOwnerAndPersists() async {
        let keychain = MockKeychainStore()
        let authenticator = StubAuthenticator()
        let model = makeModel(reset: StubResetAccount(), keychain: keychain, authenticator: authenticator)
        model.load()
        XCTAssertFalse(model.isAppLockEnabled)
        XCTAssertEqual(model.appLockTitle, String(localized: "Require Face ID"))

        await model.setAppLock(true)
        XCTAssertEqual(authenticator.requestCount, 1)
        let reloaded = makeModel(reset: StubResetAccount(), keychain: keychain)
        reloaded.load()
        XCTAssertTrue(reloaded.isAppLockEnabled)

        await model.setAppLock(false)
        XCTAssertFalse(model.isAppLockEnabled)
        XCTAssertEqual(authenticator.requestCount, 1, "Turning the lock off doesn't ask again")
    }

    func testAppLockStaysOffWhenTheOwnerCancels() async {
        let model = makeModel(reset: StubResetAccount(), authenticator: StubAuthenticator(succeeds: false))
        await model.setAppLock(true)
        XCTAssertFalse(model.isAppLockEnabled)
    }

    func testAppLockNeedsADevicePasscode() async {
        let authenticator = StubAuthenticator(availability: .unavailable)
        let model = makeModel(reset: StubResetAccount(), authenticator: authenticator)
        await model.setAppLock(true)

        XCTAssertFalse(model.isAppLockEnabled)
        XCTAssertEqual(authenticator.requestCount, 0)
        XCTAssertNotNil(model.message)
    }

    func testDeveloperDropSwitchDrivesTheSimulator() async {
        final class RecordingSimulator: ConnectionSimulating {
            let calls = Locked<[Bool]>([])
            func setDropped(_ dropped: Bool) async { calls.withLock { $0.append(dropped) } }
        }
        let simulator = RecordingSimulator()
        let model = SettingsViewModel(
            resetAccount: StubResetAccount(),
            secureSettings: SecureSettings(keychain: MockKeychainStore()),
            authenticator: StubAuthenticator(),
            environment: .mock,
            connectionSimulator: simulator
        )
        XCTAssertTrue(model.canSimulateDrop)
        XCTAssertFalse(makeModel(reset: StubResetAccount()).canSimulateDrop, "Hidden without a simulator")

        await model.setSimulatedDrop(true)
        await model.setSimulatedDrop(false)

        XCTAssertEqual(simulator.calls.current, [true, false])
        XCTAssertFalse(model.isSimulatingDrop)
    }

    func testMockEnvironmentSaysTheDataIsSimulated() {
        XCTAssertTrue(makeModel(reset: StubResetAccount()).dataSource.contains("simulated"))
    }
}
