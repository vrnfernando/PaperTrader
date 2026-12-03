import XCTest
@testable import PaperTrader

@MainActor
final class TradeViewModelTests: XCTestCase {
    // swiftlint:disable:next implicitly_unwrapped_optional
    private var clock: FixedClock!
    // swiftlint:disable:next implicitly_unwrapped_optional
    private var repository: MockPortfolioRepository!
    // swiftlint:disable:next implicitly_unwrapped_optional
    private var executor: StubExecuteOrder!

    override func setUp() async throws {
        try await super.setUp()
        clock = FixedClock()
        repository = MockPortfolioRepository()
        executor = StubExecuteOrder(.success(try TestData.trade(.buy, quantity: "0.01", at: "60000", secondsAfterReference: 0)))
    }

    /// A model with $10,000, the BTCUSDT rules, a connected stream and a fresh 60,000 quote.
    private func makeModel(connected: Bool = true, tick: Bool = true) async throws -> TradeViewModel {
        let model = TradeViewModel(
            executeOrder: executor,
            portfolio: repository,
            marketData: MockMarketDataRepository(),
            stream: MockLiveMarketStream(),
            clock: clock,
            config: .standard,
            refreshInterval: nil
        )
        await model.reloadWallet()
        model.setRules(try TestData.btcusdtRules())
        model.apply(connection: connected ? .connected : .offline)
        if tick { model.receive(try TestData.tick("60000", receivedAt: clock.uptime)) }
        return model
    }

    // MARK: Validation messages

    func testValidAmountShowsEstimateAndAllowsReview() async throws {
        let model = try await makeModel()
        model.editAmount("600")

        XCTAssertNil(model.validationMessage)
        let estimate = try XCTUnwrap(model.estimate)
        XCTAssertTrue(estimate.contains(Formatters.btc(try btc("0.01"))), estimate)
        XCTAssertTrue(estimate.contains(Formatters.usd(try price("60000"))), estimate)
        XCTAssertTrue(model.canReview)
    }

    func testUnparseableAmountShowsInvalidAmount() async throws {
        let model = try await makeModel()
        model.editAmount("abc")

        XCTAssertEqual(model.validationMessage, TradingError.invalidAmount.userMessage)
        XCTAssertFalse(model.canReview)
    }

    func testAmountAboveBalanceShowsInsufficientFunds() async throws {
        let model = try await makeModel()
        model.editAmount("20000")

        guard case .failure(.insufficientUSD) = model.preview else {
            return XCTFail("Expected insufficient USD, got \(String(describing: model.preview))")
        }
        XCTAssertNotNil(model.validationMessage)
        XCTAssertFalse(model.canReview)
    }

    func testAmountBelowMinimumNotionalShowsMinimum() async throws {
        let model = try await makeModel()
        model.editAmount("1")

        let message = try XCTUnwrap(model.validationMessage)
        XCTAssertEqual(message, TradingError.notionalBelowMinimum(minimum: try usd("5")).userMessage)
    }

    func testSellingMoreThanHeldShowsInsufficientBTC() async throws {
        let model = try await makeModel()
        model.side = .sell
        model.mode = .btc
        model.editAmount("0.5")

        guard case .failure(.insufficientBTC) = model.preview else {
            return XCTFail("Expected insufficient BTC")
        }
        XCTAssertNotNil(model.validationMessage)
    }

    func testChangingSideOrUnitClearsTheAmount() async throws {
        let model = try await makeModel()
        model.editAmount("100")
        model.side = .sell
        XCTAssertEqual(model.amountText, "")

        model.editAmount("0.1")
        model.mode = .btc
        XCTAssertEqual(model.amountText, "")
    }

    func testMaxFillsTheWholeUSDBalance() async throws {
        let model = try await makeModel()
        model.applyFraction(.max)

        XCTAssertEqual(model.mode, .usd)
        XCTAssertEqual(model.amount, try dec("10000"))
        XCTAssertTrue(model.canReview)
    }

    // MARK: Buy disabled when stale or offline

    func testReviewDisabledWhileOfflineWithBannerInsteadOfInlineError() async throws {
        let model = try await makeModel(connected: false)
        model.editAmount("600")

        XCTAssertFalse(model.canReview)
        XCTAssertNil(model.validationMessage, "Market-state problems show in the banner, not inline")
        XCTAssertEqual(model.tradingPausedReason, TradingError.streamDisconnected.userMessage)
    }

    func testReviewDisabledWhenTheQuoteGoesStale() async throws {
        let model = try await makeModel()
        model.editAmount("600")
        XCTAssertTrue(model.canReview)

        clock.advance(seconds: 6)
        model.refresh()

        XCTAssertFalse(model.isPriceUsable)
        XCTAssertFalse(model.canReview)
        XCTAssertNotNil(model.tradingPausedReason)
        XCTAssertNil(model.validationMessage)
    }

    func testReviewDisabledBeforeTheFirstTick() async throws {
        let model = try await makeModel(tick: false)
        model.editAmount("600")

        XCTAssertFalse(model.canReview)
        XCTAssertNotNil(model.tradingPausedReason)
    }

    func testANewTickRestoresTrading() async throws {
        let model = try await makeModel()
        model.editAmount("600")
        clock.advance(seconds: 6)
        model.refresh()
        XCTAssertFalse(model.canReview)

        model.receive(try TestData.tick("60100", id: 2, receivedAt: clock.uptime))
        model.refresh()
        XCTAssertTrue(model.canReview)
    }

    // MARK: Confirmation flow

    func testReviewLocksTheQuoteAndConfirmExecutesIt() async throws {
        let model = try await makeModel()
        model.editAmount("600")
        model.review()

        guard case .confirming(let request) = model.phase else { return XCTFail("Expected confirmation") }
        XCTAssertEqual(request.quote.price, try price("60000"))
        XCTAssertEqual(request.side, .buy)
        XCTAssertNotNil(model.lockedPlan)

        // A newer tick does not change the locked request.
        model.receive(try TestData.tick("61000", id: 2, receivedAt: clock.uptime))
        model.refresh()
        guard case .confirming(let stillLocked) = model.phase else { return XCTFail("Expected confirmation") }
        XCTAssertEqual(stillLocked, request)

        await model.confirm()

        XCTAssertEqual(executor.requests, [request])
        XCTAssertEqual(model.phase, .editing)
        XCTAssertEqual(model.amountText, "")
        XCTAssertEqual(model.successCount, 1)
        XCTAssertNotNil(model.toast)
        XCTAssertNotNil(model.lastTrade)
    }

    func testCancelReturnsToEditingWithoutExecuting() async throws {
        let model = try await makeModel()
        model.editAmount("600")
        model.review()
        model.cancelConfirmation()

        XCTAssertEqual(model.phase, .editing)
        XCTAssertEqual(model.amountText, "600")
        await model.confirm()
        XCTAssertTrue(executor.requests.isEmpty)
    }

    func testRejectedOrderShowsTheErrorUntilTheUserEdits() async throws {
        executor = StubExecuteOrder(.failure(.stalePrice(age: .seconds(7))))
        let model = try await makeModel()
        model.editAmount("600")
        model.review()
        await model.confirm()

        XCTAssertEqual(model.phase, .editing)
        XCTAssertEqual(model.failureCount, 1)
        XCTAssertEqual(model.validationMessage, TradingError.stalePrice(age: .seconds(7)).userMessage)
        XCTAssertEqual(model.amountText, "600", "The amount is kept so the user can retry")

        model.editAmount("601")
        XCTAssertNil(model.validationMessage)
    }

    func testReviewDoesNothingWhenOffline() async throws {
        let model = try await makeModel(connected: false)
        model.editAmount("600")
        model.review()
        XCTAssertEqual(model.phase, .editing)
    }

    // MARK: Parsing

    func testAmountParserAcceptsBothDecimalSeparators() throws {
        let german = Locale(identifier: "de_DE")
        let american = Locale(identifier: "en_US")
        XCTAssertEqual(AmountParser.parse("1,5", locale: german), try dec("1.5"))
        XCTAssertEqual(AmountParser.parse("1.5", locale: german), try dec("1.5"))
        XCTAssertEqual(AmountParser.parse("1.5", locale: american), try dec("1.5"))
        XCTAssertEqual(AmountParser.parse("1,5", locale: american), try dec("1.5"))
        XCTAssertEqual(AmountParser.parse("$1,250.75", locale: american), try dec("1250.75"))
        XCTAssertNil(AmountParser.parse("1.2.3", locale: american))
        XCTAssertNil(AmountParser.parse("", locale: american))
    }
}
