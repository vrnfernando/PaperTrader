import XCTest
@testable import PaperTrader

final class ObservePortfolioUseCaseTests: XCTestCase {
    private let repository = MockPortfolioRepository()
    private let stream = MockLiveMarketStream()
    private let clock = FixedClock()

    func testStartsUnvaluedWithoutSnapshot() async throws {
        var portfolios = makeUseCase().execute().makeAsyncIterator()

        let first = try await portfolios.nextValue()

        XCTAssertEqual(first.valuation, .unavailable)
        XCTAssertEqual(first.wallet, .initial)
        XCTAssertEqual(first.totalValue, Money(10_000))
    }

    func testStartsFromSnapshotPriceAsEstimate() async throws {
        let snapshot = PortfolioSnapshot(wallet: .initial, price: try price("59000"), takenAt: TestData.referenceDate)
        repository.state.withLock {
            $0.snapshot = snapshot
            $0.wallet = Wallet(usd: Money(0), btc: BTCAmount(1) ?? .zero) ?? .initial
        }
        var portfolios = makeUseCase().execute().makeAsyncIterator()

        let first = try await portfolios.nextValue()

        XCTAssertEqual(first.valuation, .lastKnown(try price("59000"), asOf: TestData.referenceDate))
        XCTAssertTrue(first.isEstimate)
        XCTAssertEqual(first.totalValue, try usd("59000"))
    }

    func testPriceTickRevaluesLive() async throws {
        repository.state.withLock { $0.wallet = Wallet(usd: Money(100), btc: BTCAmount(2) ?? .zero) ?? .initial }
        var portfolios = makeUseCase().execute().makeAsyncIterator()
        _ = try await portfolios.next()

        stream.send(try tick("60000", id: 1))
        let updated = try await portfolios.nextValue()

        XCTAssertEqual(updated.valuation, .live(try price("60000")))
        XCTAssertFalse(updated.isEstimate)
        XCTAssertEqual(updated.totalValue, try usd("120100"))
    }

    func testLedgerChangeReloadsWalletAndCostBasis() async throws {
        var portfolios = makeUseCase().execute().makeAsyncIterator()
        _ = try await portfolios.next()
        let trade = try TestData.trade(.buy, quantity: "0.1", at: "50000", secondsAfterReference: 1)
        let afterTrade = try wallet(usd: "5000", btc: "0.1")

        try await repository.execute(trade, resulting: afterTrade)
        let updated = try await portfolios.nextValue()

        XCTAssertEqual(updated.wallet, afterTrade)
        XCTAssertEqual(updated.averageCost, try price("50000"))
    }

    func testDisconnectDowngradesLivePriceToLastKnown() async throws {
        var portfolios = makeUseCase().execute().makeAsyncIterator()
        _ = try await portfolios.next()
        stream.send(try tick("60000", id: 1))
        _ = try await portfolios.next()
        let tickTime = clock.now
        clock.advance(seconds: 30)

        stream.send(.reconnecting(attempt: 1))
        let updated = try await portfolios.nextValue()

        XCTAssertEqual(updated.valuation, .lastKnown(try price("60000"), asOf: tickTime))
        XCTAssertTrue(updated.isEstimate)
    }

    func testConnectionChangesWithoutLivePriceEmitNothing() async throws {
        var portfolios = makeUseCase().execute().makeAsyncIterator()
        _ = try await portfolios.next()

        stream.send(.offline)
        stream.send(.connected)
        repository.notifyChange()
        let next = try await portfolios.nextValue()

        // The next emission is the reload, not a connection-driven one.
        XCTAssertEqual(next.valuation, .unavailable)
    }

    func testLoadFailureEndsStreamWithError() async {
        repository.state.withLock { $0.loadError = MockError(name: "disk") }
        var portfolios = makeUseCase().execute().makeAsyncIterator()

        do {
            _ = try await portfolios.next()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? MockError, MockError(name: "disk"))
        }
    }

    private func makeUseCase() -> DefaultObservePortfolioUseCase {
        DefaultObservePortfolioUseCase(repository: repository, stream: stream, clock: clock, initialCapital: Money(10_000))
    }

    private func tick(_ priceText: String, id: Int64) throws -> PriceTick {
        PriceTick(
            price: try price(priceText),
            quantity: try btc("0.01"),
            tradeId: id,
            tradeTime: clock.now,
            receivedAt: clock.uptime
        )
    }
}
