import Foundation
import Observation
import OSLog

/// The Market screen: live price header, 24-hour stats, connection state and the chart.
@MainActor
@Observable
final class MarketViewModel {
    enum ChartState: Equatable {
        case loading
        case loaded(CandleSeries)
        /// The network failed; showing cached candles last updated at `since`.
        case stale(CandleSeries, since: Date)
        case failed(String)

        var series: CandleSeries? {
            switch self {
            case .loaded(let series), .stale(let series, _): series
            case .loading, .failed: nil
            }
        }
    }

    private(set) var interval: CandleInterval = .oneMinute
    private(set) var chartState: ChartState = .loading
    /// The displayed price, refreshed at most every `displayInterval`.
    private(set) var price: Price?
    private(set) var priceDirection: PriceDirection = .flat
    private(set) var stats: MarketStats?
    private(set) var connection: StreamConnectionState = .idle

    @ObservationIgnored private let loadChart: any LoadChartUseCase
    @ObservationIgnored private let backfill: any BackfillChartUseCase
    @ObservationIgnored private let marketData: any MarketDataRepository
    @ObservationIgnored private let stream: any LiveMarketStream
    @ObservationIgnored private let clock: any Clock
    @ObservationIgnored private let sleeper: any Sleeper
    @ObservationIgnored private let displayInterval: Duration?
    /// The newest tick, kept at full rate; published to `price` by `flushDisplay()`.
    @ObservationIgnored private var pendingTick: PriceTick?
    @ObservationIgnored private var chartTask: Task<Void, Never>?
    @ObservationIgnored private var resyncTask: Task<Void, Never>?
    @ObservationIgnored private var chartGeneration = 0
    /// Counts `run()` calls, so a run that is winding down never stops the work of a newer one.
    @ObservationIgnored private var runGeneration = 0

    /// `displayInterval: nil` turns the display timer off; tests call `flushDisplay()`.
    init(
        loadChart: any LoadChartUseCase,
        backfill: any BackfillChartUseCase,
        marketData: any MarketDataRepository,
        stream: any LiveMarketStream,
        clock: any Clock,
        sleeper: any Sleeper = TaskSleeper(),
        displayInterval: Duration? = .milliseconds(125)
    ) {
        self.loadChart = loadChart
        self.backfill = backfill
        self.marketData = marketData
        self.stream = stream
        self.clock = clock
        self.sleeper = sleeper
        self.displayInterval = displayInterval
    }

    /// Consumes the live feed until cancelled. Call from `.task {}`.
    func run() async {
        runGeneration += 1
        let generation = runGeneration
        if chartTask == nil { select(interval) }
        let ticks = stream.priceTicks()
        let statsUpdates = stream.statsUpdates()
        let states = stream.connectionStates()
        async let seeded: Void = seedFromREST()

        await withTaskGroup(of: Void.self) { group in
            group.addTask { for await tick in ticks { await self.receive(tick) } }
            group.addTask { for await value in statsUpdates { await self.apply(stats: value) } }
            group.addTask { for await state in states { await self.apply(connection: state) } }
            if let displayInterval {
                group.addTask {
                    while !Task.isCancelled {
                        guard (try? await self.sleeper.sleep(for: displayInterval)) != nil else { return }
                        await self.flushDisplay()
                    }
                }
            }
        }
        _ = await seeded
        // SwiftUI starts the next `.task` before the cancelled one has finished, e.g. when the
        // user returns to the tab. Only the newest run may stop the chart.
        guard generation == runGeneration else { return }
        chartTask?.cancel()
        chartTask = nil
        resyncTask?.cancel()
        resyncTask = nil
    }

    /// Switches the chart interval: cancels the previous load and its live updates, shows the
    /// skeleton, and ignores any late response from the previous interval.
    func select(_ newInterval: CandleInterval) {
        interval = newInterval
        chartGeneration += 1
        let generation = chartGeneration
        chartTask?.cancel()
        chartState = .loading
        let updates = stream.candleUpdates(interval: newInterval)
        chartTask = Task { [loadChart] in
            do {
                let data = try await loadChart.execute(interval: newInterval)
                guard !Task.isCancelled, generation == self.chartGeneration else { return }
                switch data.freshness {
                case .live: self.chartState = .loaded(data.series)
                case .cached(let since): self.chartState = .stale(data.series, since: since)
                }
            } catch {
                guard !Task.isCancelled, generation == self.chartGeneration else { return }
                let message = (error as? MarketDataError)?.userMessage
                self.chartState = .failed(message ?? String(localized: "The chart couldn't be loaded."))
                return
            }
            for await candle in updates {
                guard generation == self.chartGeneration else { return }
                self.apply(candle: candle)
            }
        }
    }

    func retryChart() {
        select(interval)
    }

    // MARK: - Inputs (internal for tests)

    func receive(_ tick: PriceTick) {
        pendingTick = tick
        // Show the first price at once; later ones wait for the display timer.
        if price == nil { flushDisplay() }
    }

    /// Publishes the newest pending tick, so the UI updates at most once per display interval.
    func flushDisplay() {
        guard let tick = pendingTick else { return }
        pendingTick = nil
        priceDirection = PriceDirection(from: price, to: tick.price)
        price = tick.price
    }

    func apply(stats value: MarketStats) {
        stats = value
    }

    func apply(connection state: StreamConnectionState) {
        let regained = state.isConnected && !connection.isConnected
        connection = state
        if regained { resync() }
    }

    /// Runs on every (re)connect, including returning to the foreground: fills the chart gap
    /// left while disconnected and refreshes the 24-hour stats.
    func resync() {
        resyncTask?.cancel()
        let generation = chartGeneration
        let interval = interval
        let lastOpenTime: Date?
        switch chartState {
        case .loading:
            // The load in flight already covers up to now.
            lastOpenTime = nil
        case .failed:
            select(interval)
            lastOpenTime = nil
        case .loaded(let series), .stale(let series, _):
            lastOpenTime = series.lastOpenTime
        }
        let needsBackfill = chartState.series != nil
        resyncTask = Task { [backfill, marketData] in
            async let refreshedStats = try? marketData.stats24h()
            if needsBackfill {
                do {
                    let fill = try await backfill.execute(interval: interval, lastOpenTime: lastOpenTime)
                    if !Task.isCancelled, generation == self.chartGeneration, let current = self.chartState.series {
                        self.chartState = .loaded(fill.applied(to: current))
                    }
                } catch {
                    Log.app.notice("Chart backfill failed: \(String(describing: error), privacy: .public)")
                }
            }
            if let value = await refreshedStats, !Task.isCancelled { self.stats = value }
        }
    }

    func apply(candle: Candle) {
        guard candle.interval == interval else { return }
        switch chartState {
        case .loaded(var series):
            series.apply(candle)
            chartState = .loaded(series)
        case .stale(var series, let since):
            series.apply(candle)
            chartState = .stale(series, since: since)
        case .loading, .failed:
            break
        }
    }

    private func seedFromREST() async {
        async let latest = try? marketData.latestPrice()
        async let daily = try? marketData.stats24h()
        if let value = await latest, price == nil { price = value }
        if let value = await daily, stats == nil { stats = value }
    }
}
