import SwiftData
import XCTest
@testable import PaperTrader

/// A sleeper that never wakes on its own, so the replayed stream only moves when the test calls
/// `step()`. Cancellation (from `stop()`) ends the wait.
private struct ManualSleeper: Sleeper {
    func sleep(for _: Duration) async throws {
        try await Task.sleep(for: .seconds(3_600))
    }
}

/// The real chart, trade and engine stack over the Mock market, with time controlled by the test.
@MainActor
private struct Harness {
    let clock: FixedClock
    let stream: ReplayMarketStream
    let market: MarketViewModel
    let trade: TradeViewModel
    let engine: TradingEngine
    let portfolio: MockPortfolioRepository
    let container: ModelContainer

    init() throws {
        clock = FixedClock()
        guard let synthetic = SyntheticMarket(seed: 7) else { throw MockError.notConfigured }
        stream = ReplayMarketStream(market: synthetic, clock: clock, sleeper: ManualSleeper())
        container = try PersistenceStack.makeContainer(inMemory: true)
        let marketData = BinanceMarketDataRepository(
            remote: MockMarketDataSource(market: synthetic, clock: clock),
            cache: MarketCacheStore(modelContainer: container),
            clock: clock
        )
        portfolio = MockPortfolioRepository()
        engine = TradingEngine(repository: portfolio, marketData: marketData, clock: clock)
        market = MarketViewModel(
            loadChart: DefaultLoadChartUseCase(repository: marketData),
            backfill: DefaultBackfillChartUseCase(repository: marketData, clock: clock),
            marketData: marketData,
            stream: stream,
            clock: clock,
            displayInterval: nil
        )
        trade = TradeViewModel(
            executeOrder: DefaultExecuteMarketOrderUseCase(executor: engine),
            portfolio: portfolio,
            marketData: marketData,
            stream: stream,
            clock: clock,
            config: .standard,
            refreshInterval: nil
        )
    }

    func isReady() -> Bool {
        market.chartState.series != nil && trade.wallet != nil && trade.rules != nil
    }

    func isConnected() -> Bool {
        market.connection == .connected && trade.connection == .connected
    }

    /// Whether the trade sheet would let the user review an order right now.
    func canTrade() -> Bool {
        trade.refresh()
        return trade.canReview
    }

    /// The chart reaches the current minute, with one candle per minute and no repeats.
    func chartIsContinuousUpToNow() -> Bool {
        guard let candles = market.chartState.series?.candles, let last = candles.last else { return false }
        let openTimes = candles.map(\.openTime)
        let evenlySpaced = zip(openTimes, openTimes.dropFirst()).allSatisfy { $1.timeIntervalSince($0) == 60 }
        return evenlySpaced
            && Set(openTimes).count == openTimes.count
            && last.openTime == SyntheticMarket.bucketStart(clock.now, interval: .oneMinute)
    }
}

@MainActor
final class ResilienceIntegrationTests: XCTestCase {
    private var tasks: [Task<Void, Never>] = []

    override func tearDown() async throws {
        tasks.forEach { $0.cancel() }
        tasks = []
        try await super.tearDown()
    }

    private func startScreens(_ harness: Harness) {
        let market = harness.market
        let trade = harness.trade
        tasks.append(Task { await market.run() })
        tasks.append(Task { await trade.run() })
    }

    /// Connects, delivers a first tick, and waits until an order of $100 could be reviewed.
    private func becomeTradable(_ harness: Harness) async throws {
        try await waitUntil("chart and trade ready") { await harness.isReady() }
        try await waitUntil("connected") { await harness.isConnected() }
        await harness.stream.step()
        harness.trade.editAmount("100")
        try await waitUntil("tradable") { await harness.canTrade() }
    }

    func testDisconnectPausesTradingAndReconnectBackfillsWithoutGapsThenResumes() async throws {
        let harness = try Harness()
        await harness.engine.observeStream(harness.stream)
        startScreens(harness)
        await harness.stream.start()
        try await becomeTradable(harness)

        // The connection drops: trading pauses at once.
        await harness.stream.setDropped(true)
        try await waitUntil("offline") { await harness.trade.connection == .offline }
        XCTAssertFalse(harness.canTrade())
        XCTAssertEqual(harness.trade.tradingPausedReason, TradingError.streamDisconnected.userMessage)
        XCTAssertNil(harness.trade.validationMessage, "Offline is a banner, not an input error")

        // Seven minutes pass with no data, so the chart falls behind.
        harness.clock.advance(seconds: 7 * 60)
        await harness.stream.step()
        XCTAssertFalse(harness.chartIsContinuousUpToNow())

        // The connection returns: the chart is backfilled with no duplicates or gaps.
        await harness.stream.setDropped(false)
        try await waitUntil("backfilled") { await harness.chartIsContinuousUpToNow() }
        XCTAssertFalse(harness.canTrade(), "The last quote is minutes old until a new tick arrives")

        // A fresh tick re-enables trading, and the engine accepts the order.
        await harness.stream.step()
        try await waitUntil("tradable again") { await harness.canTrade() }
        harness.trade.review()
        await harness.trade.confirm()
        XCTAssertEqual(harness.trade.successCount, 1, harness.trade.validationMessage ?? "")
        XCTAssertEqual(harness.portfolio.state.current.trades.count, 1)
    }

    func testBackgroundThenForegroundReconnectsBackfillsAndResumesTrading() async throws {
        let harness = try Harness()
        let stream = harness.stream
        let app = AppViewModel(dependencies: AppViewModel.Dependencies(
            prepare: { [engine = harness.engine] in
                await engine.observeStream(stream)
                await stream.start()
            },
            stream: stream,
            portfolio: harness.portfolio,
            recoverer: harness.engine,
            resetAccount: StubResetAccount(),
            secureSettings: SecureSettings(keychain: MockKeychainStore()),
            authenticator: StubAuthenticator()
        ))
        startScreens(harness)
        await app.launch()
        try await becomeTradable(harness)

        // Background: the socket closes and trading pauses.
        await app.handle(.background)
        try await waitUntil("stream closed") { await harness.trade.connection == .idle }
        XCTAssertFalse(harness.canTrade())

        harness.clock.advance(seconds: 5 * 60)

        // Foreground: reconnect, backfill, fresh stats, then trading resumes on the next tick.
        await app.handle(.active)
        try await waitUntil("reconnected") { await harness.market.connection == .connected }
        try await waitUntil("backfilled") { await harness.chartIsContinuousUpToNow() }
        try await waitUntil("stats refreshed") {
            await harness.market.stats?.updatedAt == harness.clock.now
        }
        await harness.stream.step()
        try await waitUntil("tradable again") { await harness.canTrade() }
    }
}
