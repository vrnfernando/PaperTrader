import XCTest
@testable import PaperTrader

@MainActor
final class AppViewModelTests: XCTestCase {
    private let stream = MockLiveMarketStream()
    private let portfolio = MockPortfolioRepository()
    private let recoverer = StubLedgerRecoverer()
    private let reset = StubResetAccount()
    private let keychain = MockKeychainStore()
    private let authenticator = StubAuthenticator()
    private var prepareCount = 0

    private func makeModel(lockEnabled: Bool = false, allowsAppLock: Bool = true) throws -> AppViewModel {
        let settings = SecureSettings(keychain: keychain)
        if lockEnabled { try settings.setAppLockEnabled(true) }
        let stream = stream
        return AppViewModel(
            dependencies: AppViewModel.Dependencies(
                prepare: { [weak self] in
                    self?.prepareCount += 1
                    await stream.start()
                },
                stream: stream,
                portfolio: portfolio,
                recoverer: recoverer,
                resetAccount: reset,
                secureSettings: settings,
                authenticator: authenticator
            ),
            allowsAppLock: allowsAppLock
        )
    }

    // MARK: Lifecycle

    func testLaunchPreparesOnceWithoutLockByDefault() async throws {
        let model = try makeModel()
        await model.launch()
        await model.launch()

        XCTAssertEqual(prepareCount, 1)
        XCTAssertEqual(model.lock, .unlocked)
        XCTAssertEqual(authenticator.requestCount, 0)
    }

    func testBackgroundClosesTheStreamAndForegroundReconnects() async throws {
        let model = try makeModel()
        await model.launch()
        XCTAssertEqual(stream.startCount, 1)

        await model.handle(.inactive)
        XCTAssertEqual(stream.stopCount, 0, "Inactive (e.g. Control Center) keeps the stream")

        await model.handle(.background)
        await model.handle(.background)
        XCTAssertTrue(model.isInBackground)
        XCTAssertEqual(stream.stopCount, 1)

        await model.handle(.inactive)
        await model.handle(.active)
        XCTAssertFalse(model.isInBackground)
        XCTAssertEqual(stream.startCount, 2)

        await model.handle(.active)
        XCTAssertEqual(stream.startCount, 2, "Already active: nothing to do")
    }

    func testQuickBackgroundForegroundRunsInOrder() async throws {
        let model = try makeModel()
        await model.launch()

        // Like `onChange(of: scenePhase)`: one main-actor task per change, started in order.
        let background = Task { await model.handle(.background) }
        let active = Task { await model.handle(.active) }
        await background.value
        await active.value

        XCTAssertEqual(stream.stopCount, 1)
        XCTAssertEqual(stream.startCount, 2)
        XCTAssertFalse(model.isInBackground)
    }

    // MARK: App lock

    func testLockedLaunchAsksToUnlock() async throws {
        let model = try makeModel(lockEnabled: true)
        await model.launch()

        XCTAssertEqual(authenticator.requestCount, 1)
        XCTAssertEqual(model.lock, .unlocked)
    }

    func testFailedUnlockStaysLockedUntilRetried() async throws {
        authenticator.setSucceeds(false)
        let model = try makeModel(lockEnabled: true)
        await model.launch()
        XCTAssertEqual(model.lock, .locked)

        authenticator.setSucceeds(true)
        await model.unlock()
        XCTAssertEqual(model.lock, .unlocked)
    }

    func testReturningFromBackgroundLocksAndAsksAgain() async throws {
        let model = try makeModel(lockEnabled: true)
        await model.launch()

        authenticator.setSucceeds(false)
        await model.handle(.background)
        XCTAssertEqual(model.lock, .locked)

        await model.handle(.active)
        XCTAssertEqual(authenticator.requestCount, 2)
        XCTAssertEqual(model.lock, .locked)
    }

    func testUITestsNeverLock() async throws {
        let model = try makeModel(lockEnabled: true, allowsAppLock: false)
        await model.launch()
        await model.handle(.background)

        XCTAssertEqual(model.lock, .unlocked)
        XCTAssertEqual(authenticator.requestCount, 0)
    }

    // MARK: Ledger recovery

    func testIntegrityMismatchAsksForRecoveryAndRebuilds() async throws {
        portfolio.state.withLock { $0.integrity = .mismatch }
        let model = try makeModel()
        await model.launch()
        XCTAssertEqual(model.recovery, .needed)

        await model.rebuildFromLedger()

        XCTAssertEqual(recoverer.callCount, 1)
        XCTAssertEqual(model.recovery, .none)
        XCTAssertNotNil(model.message)
    }

    func testIntegrityMismatchCanResetInstead() async throws {
        portfolio.state.withLock { $0.integrity = .mismatch }
        let model = try makeModel()
        await model.launch()

        await model.resetAfterMismatch()

        XCTAssertEqual(reset.callCount, 1)
        XCTAssertEqual(recoverer.callCount, 0)
        XCTAssertEqual(model.recovery, .none)
    }

    func testFailedRebuildKeepsAskingAndNothingRunsWhenValid() async throws {
        let model = try makeModel()
        await model.launch()
        XCTAssertEqual(model.recovery, .none)
        await model.rebuildFromLedger()
        XCTAssertEqual(recoverer.callCount, 0, "No recovery without a mismatch")

        let failing = StubLedgerRecoverer(error: .notConfigured)
        portfolio.state.withLock { $0.integrity = .mismatch }
        let settings = SecureSettings(keychain: keychain)
        let second = AppViewModel(dependencies: AppViewModel.Dependencies(
            prepare: {},
            stream: stream,
            portfolio: portfolio,
            recoverer: failing,
            resetAccount: reset,
            secureSettings: settings,
            authenticator: authenticator
        ))
        await second.launch()
        await second.rebuildFromLedger()
        XCTAssertEqual(second.recovery, .needed)
        XCTAssertNotNil(second.message)
    }
}
