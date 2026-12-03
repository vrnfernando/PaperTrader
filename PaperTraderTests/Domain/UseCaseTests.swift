import XCTest
@testable import PaperTrader

final class ExecuteMarketOrderUseCaseTests: XCTestCase {
    func testForwardsRequestToExecutorAndReturnsTrade() async throws {
        let executor = MockTradeExecutor()
        let trade = try TestData.trade(.buy, quantity: "0.01", at: "60000", secondsAfterReference: 1)
        executor.state.withLock { $0.result = .success(trade) }
        let request = OrderRequest(
            clientOrderId: UUID(),
            side: .buy,
            input: .usd(try usd("600")),
            quote: PriceQuote(price: try price("60000"), tradeId: 9, receivedAt: .seconds(1))
        )

        let result = try await DefaultExecuteMarketOrderUseCase(executor: executor).execute(request)

        XCTAssertEqual(result, trade)
        XCTAssertEqual(executor.state.current.requests, [request])
    }

    func testPropagatesTradingError() async throws {
        let executor = MockTradeExecutor()
        executor.state.withLock { $0.result = .failure(.streamDisconnected) }
        let request = OrderRequest(
            clientOrderId: UUID(),
            side: .sell,
            input: .btc(try btc("0.1")),
            quote: PriceQuote(price: try price("60000"), tradeId: 9, receivedAt: .seconds(1))
        )

        do {
            _ = try await DefaultExecuteMarketOrderUseCase(executor: executor).execute(request)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error, .streamDisconnected)
        }
    }
}

final class ResetAccountUseCaseTests: XCTestCase {
    func testResetsToConfiguredInitialWallet() async throws {
        let repository = MockPortfolioRepository()
        repository.state.withLock {
            $0.wallet = Wallet(usd: Money(5), btc: .zero) ?? .initial
        }

        try await DefaultResetAccountUseCase(repository: repository, config: .standard).execute()

        XCTAssertEqual(repository.state.current.resetTargets, [.initial])
        let walletAfterReset = try await repository.loadWallet()
        XCTAssertEqual(walletAfterReset, .initial)
    }
}

final class LoadChartUseCaseTests: XCTestCase {
    func testLoadsLiveCandlesWithDefaultLimit() async throws {
        let repository = MockMarketDataRepository()
        let candles = try [TestData.candle(minute: 1), TestData.candle(minute: 0)]
        repository.state.withLock { $0.candlesOutcome = .success(candles) }

        let chart = try await DefaultLoadChartUseCase(repository: repository).execute(interval: .oneMinute)

        XCTAssertEqual(chart.freshness, .live)
        XCTAssertEqual(chart.interval, .oneMinute)
        XCTAssertEqual(chart.series.candles.map(\.openTime), candles.reversed().map(\.openTime))
        XCTAssertEqual(repository.state.current.requests.map { $0.limit }, [500])
        XCTAssertEqual(repository.state.current.requests.map { $0.interval }, [.oneMinute])
    }

    func testFallsBackToCacheWhenNetworkFails() async throws {
        let repository = MockMarketDataRepository()
        let cachedAt = TestData.referenceDate
        let cached = CachedCandles(candles: [try TestData.candle(minute: 0)], updatedAt: cachedAt)
        repository.state.withLock {
            $0.candlesOutcome = .failure(.offline)
            $0.cached = cached
        }

        let chart = try await DefaultLoadChartUseCase(repository: repository).execute(interval: .oneMinute)

        XCTAssertEqual(chart.freshness, .cached(since: cachedAt))
        XCTAssertEqual(chart.series.candles.count, 1)
    }

    func testThrowsOriginalErrorWithoutCache() async {
        let repository = MockMarketDataRepository()
        repository.state.withLock { $0.candlesOutcome = .failure(.rateLimited(retryAfter: .seconds(30))) }

        do {
            _ = try await DefaultLoadChartUseCase(repository: repository).execute(interval: .fiveMinutes)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? MarketDataError, .rateLimited(retryAfter: .seconds(30)))
        }
    }

    func testEmptyCacheCountsAsNoCache() async {
        let repository = MockMarketDataRepository()
        repository.state.withLock {
            $0.candlesOutcome = .failure(.timeout)
            $0.cached = CachedCandles(candles: [], updatedAt: TestData.referenceDate)
        }

        do {
            _ = try await DefaultLoadChartUseCase(repository: repository).execute(interval: .oneHour)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? MarketDataError, .timeout)
        }
    }

    func testCancellationIsRethrownWithoutFallingBackToCache() async throws {
        let repository = MockMarketDataRepository()
        let cached = CachedCandles(candles: [try TestData.candle(minute: 0)], updatedAt: TestData.referenceDate)
        repository.state.withLock {
            $0.candlesOutcome = .cancelled
            $0.cached = cached
        }

        do {
            _ = try await DefaultLoadChartUseCase(repository: repository).execute(interval: .oneMinute)
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "Got \(error)")
        }
    }
}
