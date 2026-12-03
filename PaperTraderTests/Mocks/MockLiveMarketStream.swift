import Foundation
@testable import PaperTrader

/// A live stream driven by the test: values are pushed with `send`.
final class MockLiveMarketStream: LiveMarketStream {
    private struct State: Sendable {
        var tickSubscribers: [AsyncStream<PriceTick>.Continuation] = []
        var stateSubscribers: [AsyncStream<StreamConnectionState>.Continuation] = []
        var candleSubscribers: [CandleInterval: [AsyncStream<Candle>.Continuation]] = [:]
        var statsSubscribers: [AsyncStream<MarketStats>.Continuation] = []
        var startCount = 0
        var stopCount = 0
    }

    private let state = Locked(State())

    var startCount: Int { state.current.startCount }
    var stopCount: Int { state.current.stopCount }

    func connectionStates() -> AsyncStream<StreamConnectionState> {
        let (stream, continuation) = AsyncStream<StreamConnectionState>.makeStream()
        state.withLock { $0.stateSubscribers.append(continuation) }
        return stream
    }

    func priceTicks() -> AsyncStream<PriceTick> {
        let (stream, continuation) = AsyncStream<PriceTick>.makeStream()
        state.withLock { $0.tickSubscribers.append(continuation) }
        return stream
    }

    func candleUpdates(interval: CandleInterval) -> AsyncStream<Candle> {
        let (stream, continuation) = AsyncStream<Candle>.makeStream()
        state.withLock { $0.candleSubscribers[interval, default: []].append(continuation) }
        return stream
    }

    func statsUpdates() -> AsyncStream<MarketStats> {
        let (stream, continuation) = AsyncStream<MarketStats>.makeStream()
        state.withLock { $0.statsSubscribers.append(continuation) }
        return stream
    }

    func start() async {
        state.withLock { $0.startCount += 1 }
    }

    func stop() async {
        state.withLock { $0.stopCount += 1 }
    }

    func send(_ tick: PriceTick) {
        state.current.tickSubscribers.forEach { $0.yield(tick) }
    }

    func send(_ connection: StreamConnectionState) {
        state.current.stateSubscribers.forEach { $0.yield(connection) }
    }

    func send(_ candle: Candle) {
        state.current.candleSubscribers[candle.interval]?.forEach { $0.yield(candle) }
    }

    func send(_ stats: MarketStats) {
        state.current.statsSubscribers.forEach { $0.yield(stats) }
    }
}
