import Foundation
import OSLog

/// The live Binance feed over one combined-stream WebSocket (ADR-010).
///
/// One run loop owns the socket: it connects, reads frames, and on failure reconnects with
/// jittered exponential backoff, moving to the next host when a connection never delivered a
/// message. A periodic `handleTick()` pings the server, closes a silent socket, and rotates the
/// connection before the server's 24-hour limit. While the device is offline the loop waits for
/// the network instead of burning attempts.
actor BinanceStreamClient: LiveMarketStream {
    struct Dependencies: Sendable {
        var socket: any WebSocketClient
        var connectivity: any ConnectivityMonitoring
        var clock: any Clock
        var sleeper: any Sleeper = TaskSleeper()
        var jitter: any JitterSource = SystemJitter()
        var policy: ReconnectPolicy = .standard
        var hosts: [URL] = BinanceStreamEndpoints.hosts
        /// How often `handleTick()` runs. `nil` disables the timer; tests call it directly.
        var tickInterval: Duration? = .seconds(1)
    }

    /// Why a connection ended.
    private enum EndReason: Sendable {
        case failed
        case silent
        case serverShutdown
        case rotation
        case offline
        case stopped
    }

    private struct ConnectionOutcome: Sendable {
        let reason: EndReason
        let receivedMessage: Bool
        let lifetime: Duration
    }

    private struct ActiveConnection: Sendable {
        let id: Int
        let socket: any WebSocketConnection
        let openedAt: Duration
        var lastMessageAt: Duration
        var lastPingAt: Duration
        var receivedMessage = false
        var subscribed: Set<CandleInterval>
        var endReason: EndReason?
    }

    nonisolated private let states = Broadcaster<StreamConnectionState>(bufferSize: 16, initial: .idle)
    nonisolated private let ticks = Broadcaster<PriceTick>(bufferSize: 256)
    nonisolated private let stats = Broadcaster<MarketStats>(bufferSize: 4)
    nonisolated private let candles = KeyedBroadcaster<CandleInterval, Candle>(bufferSize: 64)

    private let dependencies: Dependencies
    private let decoder = JSONDecoder()

    private var currentState: StreamConnectionState = .idle
    private var connection: ActiveConnection?
    private var nextConnectionId = 0
    private var nextRequestId = 0
    private var hostIndex = 0
    private var attempt = 0
    private var networkAvailable = true
    private var networkWaiters: [CheckedContinuation<Void, Never>] = []
    private var sequencer = StreamSequencer()
    private var budget: ConnectionAttemptBudget
    private var throttle: OutboundThrottle
    private var tasks: [Task<Void, Never>] = []

    init(dependencies: Dependencies) {
        self.dependencies = dependencies
        budget = ConnectionAttemptBudget(limit: dependencies.policy.attemptBudget, window: dependencies.policy.attemptWindow)
        throttle = OutboundThrottle(spacing: dependencies.policy.minimumSendSpacing)
    }

    // MARK: - LiveMarketStream

    nonisolated func connectionStates() -> AsyncStream<StreamConnectionState> {
        states.subscribe()
    }

    nonisolated func priceTicks() -> AsyncStream<PriceTick> {
        ticks.subscribe()
    }

    nonisolated func statsUpdates() -> AsyncStream<MarketStats> {
        stats.subscribe()
    }

    nonisolated func candleUpdates(interval: CandleInterval) -> AsyncStream<Candle> {
        let stream = candles.subscribe(interval) { [weak self] in
            Task { await self?.syncKlineSubscriptions() }
        }
        Task { await self.syncKlineSubscriptions() }
        return stream
    }

    func start() {
        guard tasks.isEmpty else { return }
        tasks.append(Task { await self.observeConnectivity() })
        tasks.append(Task { await self.run() })
        if let interval = dependencies.tickInterval {
            tasks.append(Task { await self.runTimer(every: interval) })
        }
    }

    func stop() async {
        let running = tasks
        tasks = []
        running.forEach { $0.cancel() }
        resumeNetworkWaiters()
        if let socket = connection?.socket {
            connection?.endReason = .stopped
            socket.close()
        }
        for task in running { await task.value }
        connection = nil
        attempt = 0
        publish(.idle)
    }

    // MARK: - Timer

    /// Closes a silent socket, rotates an old one, and pings when due.
    func handleTick() {
        guard var active = connection, active.endReason == nil else { return }
        let now = dependencies.clock.uptime
        let policy = dependencies.policy

        if now - active.lastMessageAt > policy.silenceTimeout {
            Log.stream.notice("No message for \(policy.silenceTimeout, privacy: .public); reconnecting")
            end(active, reason: .silent)
        } else if now - active.openedAt >= policy.maxConnectionAge {
            Log.stream.info("Rotating connection before the 24-hour limit")
            end(active, reason: .rotation)
        } else if now - active.lastPingAt >= policy.pingInterval {
            active.lastPingAt = now
            connection = active
            let socket = active.socket
            Task {
                do {
                    try await socket.sendPing()
                } catch {
                    Log.stream.notice("Ping failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    private func runTimer(every interval: Duration) async {
        while !Task.isCancelled {
            do {
                try await dependencies.sleeper.sleep(for: interval)
            } catch {
                return
            }
            handleTick()
        }
    }

    // MARK: - Run loop

    private func run() async {
        while !Task.isCancelled {
            await waitForNetwork()
            guard !Task.isCancelled else { return }
            guard await waitForAttemptBudget() else { return }

            if attempt == 0 { publish(.connecting) }
            let outcome = await connect(to: dependencies.hosts[hostIndex % dependencies.hosts.count])
            guard await recover(from: outcome) else { return }
        }
    }

    /// Records an attempt, or sleeps when the budget is used up. Returns `false` when cancelled.
    private func waitForAttemptBudget() async -> Bool {
        while true {
            let delay = budget.delay(at: dependencies.clock.uptime)
            guard delay > .zero else { break }
            Log.stream.notice("Connection attempt budget used up; waiting \(delay, privacy: .public)")
            guard (try? await dependencies.sleeper.sleep(for: delay)) != nil else { return false }
        }
        budget.record(at: dependencies.clock.uptime)
        return true
    }

    /// Updates the attempt counter and host after a connection ends, sleeping the backoff when it
    /// failed. Returns `false` when the loop should stop.
    private func recover(from outcome: ConnectionOutcome) async -> Bool {
        switch outcome.reason {
        case .stopped:
            return false
        case .serverShutdown, .rotation, .offline:
            attempt = 0
            return true
        case .failed, .silent:
            if !outcome.receivedMessage { hostIndex += 1 }
            if outcome.lifetime >= dependencies.policy.stableConnection { attempt = 0 }
            attempt += 1
            guard networkAvailable else { return true }
            publish(.reconnecting(attempt: attempt))
            let delay = dependencies.policy.backoff.delay(forAttempt: attempt, jitter: dependencies.jitter)
            return (try? await dependencies.sleeper.sleep(for: delay)) != nil
        }
    }

    /// Runs one connection until it ends.
    private func connect(to host: URL) async -> ConnectionOutcome {
        let intervals = candles.activeKeys
        guard let url = BinanceStreamEndpoints.combinedURL(host: host, intervals: intervals) else {
            return ConnectionOutcome(reason: .failed, receivedMessage: false, lifetime: .zero)
        }
        let socket = dependencies.socket.connect(to: url)
        let openedAt = dependencies.clock.uptime
        nextConnectionId += 1
        let id = nextConnectionId
        connection = ActiveConnection(
            id: id,
            socket: socket,
            openedAt: openedAt,
            lastMessageAt: openedAt,
            lastPingAt: openedAt,
            subscribed: intervals
        )
        Log.stream.info("Connecting to \(host.host() ?? "?", privacy: .public)")
        // A subscriber may have arrived between building the URL and storing the connection.
        await syncKlineSubscriptions()

        do {
            for try await message in socket.messages {
                guard connection?.id == id, connection?.endReason == nil else { break }
                receive(message, on: id)
            }
        } catch {
            Log.stream.notice("Connection failed: \(error.localizedDescription, privacy: .public)")
        }
        socket.close()

        let finished = connection?.id == id ? connection : nil
        if finished != nil { connection = nil }
        return ConnectionOutcome(
            reason: Task.isCancelled ? .stopped : (finished?.endReason ?? .failed),
            receivedMessage: finished?.receivedMessage ?? false,
            lifetime: dependencies.clock.uptime - openedAt
        )
    }

    private func receive(_ message: WebSocketMessage, on id: Int) {
        guard var active = connection, active.id == id else { return }
        let now = dependencies.clock.uptime
        active.lastMessageAt = now
        if !active.receivedMessage {
            active.receivedMessage = true
            hostIndex %= dependencies.hosts.count
            publish(.connected)
        }
        connection = active

        let data: Data
        switch message {
        case .text(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        }

        do {
            try dispatch(try decoder.decode(BinanceStreamMessage.self, from: data), receivedAt: now)
        } catch {
            Log.stream.error("Skipped malformed stream message: \(String(describing: error), privacy: .public)")
        }
    }

    private func dispatch(_ message: BinanceStreamMessage, receivedAt now: Duration) throws {
        switch message {
        case .trade(let dto):
            let tick = try BinanceStreamMapper.tick(dto, receivedAt: now)
            if sequencer.accept(tick) { ticks.yield(tick) }
        case .kline(let dto):
            let candle = try BinanceStreamMapper.candle(dto)
            if sequencer.accept(candle, eventTime: dto.eventTime) { candles.yield(candle, to: candle.interval) }
        case .miniTicker(let dto):
            stats.yield(try BinanceStreamMapper.stats(dto))
        case .serverShutdown:
            Log.stream.info("Server is shutting down; reconnecting")
            if let active = connection { end(active, reason: .serverShutdown) }
        case .reply(let id):
            Log.stream.debug("Subscription reply \(id, privacy: .public)")
        case .ignored(let type):
            Log.stream.debug("Ignored event \(type, privacy: .public)")
        }
    }

    private func end(_ active: ActiveConnection, reason: EndReason) {
        guard connection?.id == active.id else { return }
        connection?.endReason = reason
        active.socket.close()
    }

    private func publish(_ state: StreamConnectionState) {
        guard state != currentState else { return }
        currentState = state
        states.yield(state)
    }
}

// MARK: - Subscriptions and connectivity

extension BinanceStreamClient {
    /// Brings the open connection's kline streams in line with the intervals that have subscribers.
    func syncKlineSubscriptions() async {
        guard let active = connection, active.endReason == nil else { return }
        let wanted = candles.activeKeys
        let added = wanted.subtracting(active.subscribed)
        let removed = active.subscribed.subtracting(wanted)
        guard !added.isEmpty || !removed.isEmpty else { return }
        // Record first: another call may run while this one waits for a send slot.
        connection?.subscribed = wanted

        if !added.isEmpty { await send(.subscribe, intervals: added, on: active) }
        if !removed.isEmpty { await send(.unsubscribe, intervals: removed, on: active) }
    }

    private func send(
        _ method: StreamSubscriptionRequest.Method,
        intervals: Set<CandleInterval>,
        on active: ActiveConnection
    ) async {
        nextRequestId += 1
        let params = CandleInterval.allCases.filter(intervals.contains).map(BinanceStreamEndpoints.klineStream)
        let request = StreamSubscriptionRequest(method: method, params: params, id: nextRequestId)
        let wait = throttle.reserve(at: dependencies.clock.uptime)
        do {
            if wait > .zero { try await dependencies.sleeper.sleep(for: wait) }
            // A newer connection already asked for the right streams in its URL.
            guard connection?.id == active.id else { return }
            try await active.socket.send(.text(try request.jsonText()))
        } catch {
            Log.stream.notice("Subscription request failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Connectivity

    private func observeConnectivity() async {
        for await status in dependencies.connectivity.statusUpdates() {
            setNetwork(available: status.isAvailable)
        }
    }

    private func setNetwork(available: Bool) {
        guard available != networkAvailable else { return }
        networkAvailable = available
        if available {
            Log.stream.info("Network is back")
            resumeNetworkWaiters()
        } else {
            Log.stream.notice("Network is unavailable")
            publish(.offline)
            if let active = connection { end(active, reason: .offline) }
        }
    }

    private func waitForNetwork() async {
        while !networkAvailable, !Task.isCancelled {
            publish(.offline)
            attempt = 0
            await withCheckedContinuation { networkWaiters.append($0) }
        }
    }

    private func resumeNetworkWaiters() {
        let waiters = networkWaiters
        networkWaiters = []
        waiters.forEach { $0.resume() }
    }
}
