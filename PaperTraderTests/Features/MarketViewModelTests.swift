import XCTest
@testable import PaperTrader

@MainActor
final class MarketViewModelTests: XCTestCase {
    private let loader = ControlledLoadChart()
    private let marketData = MockMarketDataRepository()
    private let stream = MockLiveMarketStream()
    private let clock = FixedClock()

    private func waitForPendingLoads(_ count: Int, file: StaticString = #filePath, line: UInt = #line) async throws {
        let loader = loader
        try await waitUntil("\(count) pending loads", file: file, line: line) { loader.pendingCount == count }
    }

    private func makeModel() -> MarketViewModel {
        MarketViewModel(
            loadChart: loader,
            backfill: DefaultBackfillChartUseCase(repository: marketData, clock: clock),
            marketData: marketData,
            stream: stream,
            clock: clock,
            displayInterval: nil
        )
    }

    // MARK: Chart state transitions

    func testChartStartsLoadingThenShowsLiveSeries() async throws {
        let model = makeModel()
        XCTAssertEqual(model.chartState, .loading)

        model.select(.oneMinute)
        try await waitForPendingLoads(1)
        let series = try TestData.series(closes: ["100", "101"])
        loader.respond(.oneMinute, with: .success(ChartData(interval: .oneMinute, series: series, freshness: .live)))

        try await waitUntil("loaded") { await model.chartState == .loaded(series) }
    }

    func testCachedFallbackShowsStaleState() async throws {
        let model = makeModel()
        let since = TestData.referenceDate
        let series = try TestData.series(closes: ["100"])

        model.select(.oneMinute)
        try await waitForPendingLoads(1)
        let data = ChartData(interval: .oneMinute, series: series, freshness: .cached(since: since))
        loader.respond(.oneMinute, with: .success(data))

        try await waitUntil("stale") { await model.chartState == .stale(series, since: since) }
    }

    func testLoadFailureShowsMessageAndRetryReloads() async throws {
        let model = makeModel()

        model.select(.oneMinute)
        try await waitForPendingLoads(1)
        loader.respond(.oneMinute, with: .failure(MarketDataError.offline))
        try await waitUntil("failed") {
            await model.chartState == .failed(MarketDataError.offline.userMessage)
        }

        model.retryChart()
        XCTAssertEqual(model.chartState, .loading)
        let loader = loader
        try await waitUntil("second request") { loader.requests.count == 2 }
    }

    // MARK: Interval switching

    func testSwitchingIntervalIgnoresTheLateResponseOfThePreviousLoad() async throws {
        let model = makeModel()
        model.select(.oneMinute)
        try await waitForPendingLoads(1)

        model.select(.fiveMinutes)
        XCTAssertEqual(model.interval, .fiveMinutes)
        XCTAssertEqual(model.chartState, .loading)
        try await waitForPendingLoads(2)

        let fiveMinute = try TestData.series(closes: ["200"], interval: .fiveMinutes)
        loader.respond(.fiveMinutes, with: .success(ChartData(interval: .fiveMinutes, series: fiveMinute, freshness: .live)))
        try await waitUntil("5m loaded") { await model.chartState == .loaded(fiveMinute) }

        // The 1m response arrives late and must not replace the 5m chart.
        let oneMinute = try TestData.series(closes: ["100"])
        loader.respond(.oneMinute, with: .success(ChartData(interval: .oneMinute, series: oneMinute, freshness: .live)))
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.chartState, .loaded(fiveMinute))
    }

    func testLiveCandlesForTheSelectedIntervalUpdateTheLastCandle() async throws {
        let model = makeModel()
        let series = try TestData.series(closes: ["100", "101"])
        model.select(.oneMinute)
        try await waitForPendingLoads(1)
        loader.respond(.oneMinute, with: .success(ChartData(interval: .oneMinute, series: series, freshness: .live)))
        try await waitUntil("loaded") { await model.chartState == .loaded(series) }

        stream.send(try TestData.candle(minute: 1, close: "105", isClosed: false))
        stream.send(try TestData.candle(minute: 1, close: "999", interval: .fiveMinutes))

        try await waitUntil("updated") { await model.chartState.series?.candles.last?.close == (try? price("105")) }
        XCTAssertEqual(model.chartState.series?.candles.count, 2)
    }

    // MARK: Price throttle

    func testFirstTickShowsImmediatelyAndLaterTicksWaitForTheDisplayTimer() throws {
        let model = makeModel()

        model.receive(try TestData.tick("100", id: 1, receivedAt: .seconds(1)))
        XCTAssertEqual(model.price, try price("100"))

        model.receive(try TestData.tick("101", id: 2, receivedAt: .seconds(2)))
        model.receive(try TestData.tick("99", id: 3, receivedAt: .seconds(3)))
        model.receive(try TestData.tick("102", id: 4, receivedAt: .seconds(4)))
        XCTAssertEqual(model.price, try price("100"), "Ticks between refreshes are coalesced")

        model.flushDisplay()
        XCTAssertEqual(model.price, try price("102"), "The refresh shows only the newest tick")
        XCTAssertEqual(model.priceDirection, .up)

        model.flushDisplay()
        XCTAssertEqual(model.price, try price("102"), "Nothing pending, nothing changes")
    }

    func testDirectionFollowsTheDisplayedPrice() throws {
        let model = makeModel()
        model.receive(try TestData.tick("100", receivedAt: .seconds(1)))
        model.receive(try TestData.tick("90", receivedAt: .seconds(2)))
        model.flushDisplay()
        XCTAssertEqual(model.priceDirection, .down)
    }

    func testRunConsumesTheStreamAndSeedsFromREST() async throws {
        let stats = MarketStats(
            lastPrice: try price("60000"),
            priceChangePercent: try dec("1.5"),
            highPrice: try price("61000"),
            lowPrice: try price("59000"),
            volume: try btc("10"),
            updatedAt: TestData.referenceDate
        )
        marketData.state.withLock {
            $0.latestPrice = try? price("60000")
            $0.stats = stats
        }
        let model = makeModel()
        let task = Task { await model.run() }
        defer { task.cancel() }

        try await waitUntil("seeded") {
            let (shown, shownStats) = await (model.price, model.stats)
            return shown != nil && shownStats == stats
        }
        try await waitForPendingLoads(1)
        stream.send(.connected)
        try await waitUntil("connected") { await model.connection == .connected }
    }

    func testReturningToTheScreenKeepsTheChartLive() async throws {
        let model = makeModel()
        let series = try TestData.series(closes: ["100", "101"])
        let first = Task { await model.run() }
        try await waitForPendingLoads(1)
        loader.respond(.oneMinute, with: .success(ChartData(interval: .oneMinute, series: series, freshness: .live)))
        try await waitUntil("loaded") { await model.chartState == .loaded(series) }

        // The view disappears and reappears: the old run winds down after the new one starts.
        first.cancel()
        let second = Task { await model.run() }
        defer { second.cancel() }
        await first.value

        stream.send(try TestData.candle(minute: 1, close: "105", isClosed: false))
        try await waitUntil("live update") { await model.chartState.series?.candles.last?.close == (try? price("105")) }
        XCTAssertEqual(loader.requests.count, 1)
    }

    // MARK: Reconnect

    private func loadedModel(closes: [String] = ["100", "101"]) async throws -> (MarketViewModel, CandleSeries) {
        let model = makeModel()
        let series = try TestData.series(closes: closes)
        model.select(.oneMinute)
        try await waitForPendingLoads(1)
        loader.respond(.oneMinute, with: .success(ChartData(interval: .oneMinute, series: series, freshness: .live)))
        try await waitUntil("loaded") { await model.chartState == .loaded(series) }
        return (model, series)
    }

    private func sampleStats() throws -> MarketStats {
        MarketStats(
            lastPrice: try price("60000"),
            priceChangePercent: try dec("1.5"),
            highPrice: try price("61000"),
            lowPrice: try price("59000"),
            volume: try btc("10"),
            updatedAt: TestData.referenceDate
        )
    }

    func testReconnectBackfillsTheChartAndRefreshesStats() async throws {
        let (model, series) = try await loadedModel()
        let fill = try [TestData.candle(minute: 1, close: "105"), TestData.candle(minute: 2, close: "106")]
        let stats = try sampleStats()
        marketData.state.withLock {
            $0.backfillOutcome = .success(fill)
            $0.stats = stats
        }

        model.apply(connection: .reconnecting(attempt: 1))
        model.apply(connection: .connected)

        try await waitUntil("backfilled") { await model.chartState.series?.candles.count == 3 }
        try await waitUntil("stats") { await model.stats == stats }
        XCTAssertEqual(marketData.state.current.backfillRequests.map(\.since), [series.lastOpenTime].compactMap { $0 })
        XCTAssertEqual(model.chartState.series?.candles.map(\.close), try ["100", "105", "106"].map { try price($0) })
    }

    func testOnlyATransitionToConnectedResyncs() async throws {
        let (model, _) = try await loadedModel()
        model.apply(connection: .connected)
        let marketData = marketData
        try await waitUntil("first resync") { marketData.state.current.backfillRequests.count == 1 }

        model.apply(connection: .connected)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(marketData.state.current.backfillRequests.count, 1)
    }

    func testStaleChartBecomesLiveAfterBackfill() async throws {
        let model = makeModel()
        let series = try TestData.series(closes: ["100"])
        model.select(.oneMinute)
        try await waitForPendingLoads(1)
        let data = ChartData(interval: .oneMinute, series: series, freshness: .cached(since: TestData.referenceDate))
        loader.respond(.oneMinute, with: .success(data))
        try await waitUntil("stale") { await model.chartState == .stale(series, since: TestData.referenceDate) }

        model.apply(connection: .connected)

        try await waitUntil("live again") {
            if case .loaded = await model.chartState { return true }
            return false
        }
    }

    func testFailedChartReloadsOnReconnect() async throws {
        let model = makeModel()
        model.select(.oneMinute)
        try await waitForPendingLoads(1)
        loader.respond(.oneMinute, with: .failure(MarketDataError.offline))
        try await waitUntil("failed") {
            if case .failed = await model.chartState { return true }
            return false
        }

        model.apply(connection: .connected)

        XCTAssertEqual(model.chartState, .loading)
        let loader = loader
        try await waitUntil("reload") { loader.requests.count == 2 }
    }

    func testFailedBackfillKeepsTheChart() async throws {
        let (model, series) = try await loadedModel()
        marketData.state.withLock { $0.backfillOutcome = .failure(.offline) }

        model.apply(connection: .connected)
        let marketData = marketData
        try await waitUntil("attempted") { marketData.state.current.backfillRequests.count == 1 }
        try await Task.sleep(for: .milliseconds(20))

        XCTAssertEqual(model.chartState, .loaded(series))
    }
}
