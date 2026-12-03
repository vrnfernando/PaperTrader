import Foundation

/// `LiveMarketStream` for the Mock environment: a deterministic synthetic price walk at about
/// four ticks a second, with forming-candle and 24-hour stats updates. No network.
actor ReplayMarketStream: LiveMarketStream {
    nonisolated private let market: SyntheticMarket
    private let clock: any Clock
    private let sleeper: any Sleeper
    private let tickInterval: Duration

    nonisolated private let states = Broadcaster<StreamConnectionState>(bufferSize: 8, initial: .idle)
    nonisolated private let ticks = Broadcaster<PriceTick>(bufferSize: 64)
    nonisolated private let stats = Broadcaster<MarketStats>(bufferSize: 4)
    nonisolated private let candles = KeyedBroadcaster<CandleInterval, Candle>(bufferSize: 64)

    private var task: Task<Void, Never>?
    private var tickCount = 0
    /// While `true` the stream reports `.offline` and emits nothing (UI tests and demos).
    private var isDropped = false
    /// While `true` the stream stays connected but sends no ticks, so quotes go stale.
    private var isSilent = false

    init(
        market: SyntheticMarket,
        clock: any Clock,
        sleeper: any Sleeper = TaskSleeper(),
        tickInterval: Duration = .milliseconds(250)
    ) {
        self.market = market
        self.clock = clock
        self.sleeper = sleeper
        self.tickInterval = tickInterval
    }

    nonisolated func connectionStates() -> AsyncStream<StreamConnectionState> { states.subscribe() }
    nonisolated func priceTicks() -> AsyncStream<PriceTick> { ticks.subscribe() }
    nonisolated func statsUpdates() -> AsyncStream<MarketStats> { stats.subscribe() }
    nonisolated func candleUpdates(interval: CandleInterval) -> AsyncStream<Candle> { candles.subscribe(interval) }

    func start() {
        guard task == nil else { return }
        states.yield(.connecting)
        task = Task { [weak self] in
            await self?.markConnected()
            while !Task.isCancelled {
                guard let self, (try? await sleeper.sleep(for: tickInterval)) != nil else { return }
                await self.step()
            }
        }
    }

    func stop() async {
        let running = task
        task = nil
        running?.cancel()
        await running?.value
        states.yield(.idle)
    }

    /// Simulates losing and regaining the connection.
    func setDropped(_ dropped: Bool) {
        isDropped = dropped
        states.yield(dropped ? .offline : .connected)
    }

    /// Simulates a socket that is open but silent.
    func setSilent(_ silent: Bool) {
        isSilent = silent
    }

    /// Emits one tick and the updates that follow from it. Called by the timer, or by tests.
    func step() {
        guard !isDropped, !isSilent else { return }
        let now = clock.now
        let tick = market.nextTick(receivedAt: clock.uptime, at: now)
        ticks.yield(tick)
        for interval in candles.activeKeys {
            candles.yield(market.formingCandle(interval, applying: tick, at: now), to: interval)
        }
        tickCount += 1
        if tickCount % 4 == 1 { stats.yield(market.stats(at: now)) }
    }

    private func markConnected() {
        if !isDropped { states.yield(.connected) }
    }
}

/// `MarketDataRemoteSource` for the Mock environment: synthetic history that ends at the live
/// price, and the exchange rules bundled with the app.
struct MockMarketDataSource: MarketDataRemoteSource {
    let market: SyntheticMarket
    let clock: any Clock
    /// When set, every request fails with this error (the 429 / 451 simulations).
    var failure: MarketDataError?

    func candles(interval: CandleInterval, limit: Int, startTime: Date?) async throws -> [Candle] {
        if let failure { throw failure }
        let history = market.history(interval: interval, limit: limit, now: clock.now)
        guard let startTime else { return history }
        return history.filter { $0.openTime >= startTime }
    }

    func stats24h() async throws -> MarketStats {
        if let failure { throw failure }
        return market.stats(at: clock.now)
    }

    func latestPrice() async throws -> Price {
        if let failure { throw failure }
        return market.currentPrice
    }

    func symbolRules() async throws -> SymbolRules {
        if let failure { throw failure }
        guard let rules = BundledSymbolRules.load() else { throw MarketDataError.invalidResponse }
        return rules
    }
}
