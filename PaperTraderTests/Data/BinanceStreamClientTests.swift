import XCTest
@testable import PaperTrader

final class BinanceStreamClientTests: XCTestCase {
    private let clock = FixedClock()
    private lazy var sleeper = RecordingSleeper(advancing: clock)
    private let socket = MockWebSocketClient()
    private let network = MockConnectivityMonitor()
    private lazy var client = makeClient()

    private let hosts = ["wss://a.test", "wss://b.test", "wss://c.test"].compactMap(URL.init(string:))

    override func tearDown() async throws {
        await client.stop()
    }

    private func makeClient() -> BinanceStreamClient {
        BinanceStreamClient(dependencies: .init(
            socket: socket,
            connectivity: network,
            clock: clock,
            sleeper: sleeper,
            jitter: FixedJitter(value: 1),
            hosts: hosts,
            tickInterval: nil
        ))
    }

    // MARK: - Helpers

    private func tradeJSON(id: Int64, price: String = "56000.00") -> String {
        #"{"stream":"btcusdt@trade","data":{"e":"trade","E":1,"s":"BTCUSDT","t":\#(id),"#
            + #""p":"\#(price)","q":"0.001","T":1,"m":false}}"#
    }

    private func klineJSON(minute: Int, eventTime: Int64, close: String, closed: Bool = false) -> String {
        let open = Int64(minute) * 60_000
        let kline = #"{"t":\#(open),"T":\#(open + 59_999),"i":"1m","#
            + #""o":"1","c":"\#(close)","h":"2","l":"1","v":"1","x":\#(closed)}"#
        return #"{"stream":"btcusdt@kline_1m","data":{"e":"kline","E":\#(eventTime),"k":\#(kline)}}"#
    }

    /// Starts the client and returns the first connection after it has delivered a trade.
    private func startConnected(
        ticks: inout AsyncStream<PriceTick>.Iterator,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws -> MockWebSocketConnection {
        await client.start()
        let connection = try await socket.connection(0, file: file, line: line)
        connection.deliver(tradeJSON(id: 1))
        _ = try await ticks.nextValue(file: file, line: line)
        return connection
    }

    private func states(
        _ iterator: inout AsyncStream<StreamConnectionState>.Iterator,
        count: Int
    ) async throws -> [StreamConnectionState] {
        var values: [StreamConnectionState] = []
        for _ in 0..<count { values.append(try await iterator.nextValue()) }
        return values
    }

    // MARK: - Parsing and ordering

    func testConnectsToCombinedStreamAndPublishesTicks() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        var states = client.connectionStates().makeAsyncIterator()
        let connection = try await startConnected(ticks: &ticks)

        XCTAssertEqual(connection.url.absoluteString, "wss://a.test/stream?streams=btcusdt@trade/btcusdt@miniTicker")
        let observed = try await self.states(&states, count: 3)
        XCTAssertEqual(observed, [.idle, .connecting, .connected])

        try connection.deliverFixture("ws_trade")
        let tick = try await ticks.nextValue()
        XCTAssertEqual(tick.tradeId, 6_947_485_740)
        XCTAssertEqual(tick.price, try price("56102.07"))
        XCTAssertEqual(tick.receivedAt, clock.uptime)
    }

    func testDropsDuplicateAndOutOfOrderTrades() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        let connection = try await startConnected(ticks: &ticks)

        for id: Int64 in [5, 5, 3, 6, 4, 7] { connection.deliver(tradeJSON(id: id)) }
        var received: [Int64] = []
        for _ in 0..<3 { received.append(try await ticks.nextValue().tradeId) }
        XCTAssertEqual(received, [5, 6, 7])
    }

    func testSkipsMalformedMessages() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        let connection = try await startConnected(ticks: &ticks)

        try connection.deliverFixture("malformed_ws_trade")
        connection.deliver("not json")
        connection.deliver(tradeJSON(id: 2, price: "-1"))
        connection.deliver(tradeJSON(id: 3))

        let tick = try await ticks.nextValue()
        XCTAssertEqual(tick.tradeId, 3)
        XCTAssertFalse(connection.isClosed)
    }

    func testKlineUpdatesMergeAndOutOfOrderUpdatesAreDropped() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        var candles = client.candleUpdates(interval: .oneMinute).makeAsyncIterator()
        let connection = try await startConnected(ticks: &ticks)

        connection.deliver(klineJSON(minute: 10, eventTime: 100, close: "10"))
        connection.deliver(klineJSON(minute: 10, eventTime: 90, close: "9"))
        connection.deliver(klineJSON(minute: 9, eventTime: 200, close: "8", closed: true))
        connection.deliver(klineJSON(minute: 10, eventTime: 160, close: "11", closed: true))

        var series = CandleSeries()
        let first = try await candles.nextValue()
        series.apply(first)
        let second = try await candles.nextValue()
        series.apply(second)

        XCTAssertEqual(first.close, try price("10"))
        XCTAssertFalse(first.isClosed)
        XCTAssertEqual(second.close, try price("11"))
        XCTAssertTrue(second.isClosed)
        XCTAssertEqual(series.candles, [second])
    }

    func testPublishesStatsFromMiniTicker() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        var stats = client.statsUpdates().makeAsyncIterator()
        let connection = try await startConnected(ticks: &ticks)

        try connection.deliverFixture("ws_miniTicker")
        let value = try await stats.nextValue()
        XCTAssertEqual(value.lastPrice, try price("56102.07"))
    }

    func testLateSubscribersGetLatestValues() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        _ = try await startConnected(ticks: &ticks)

        var lateTicks = client.priceTicks().makeAsyncIterator()
        var lateStates = client.connectionStates().makeAsyncIterator()
        let tick = try await lateTicks.nextValue()
        let state = try await lateStates.nextValue()
        XCTAssertEqual(tick.tradeId, 1)
        XCTAssertEqual(state, .connected)
    }

    // MARK: - Watchdog, ping, rotation

    func testSilentConnectionIsReplaced() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        var states = client.connectionStates().makeAsyncIterator()
        let connection = try await startConnected(ticks: &ticks)

        clock.advance(seconds: 11)
        await client.handleTick()

        XCTAssertTrue(connection.isClosed)
        let next = try await socket.connection(1)
        XCTAssertEqual(next.url.host(), "a.test", "a host that worked is kept")
        let observed = try await self.states(&states, count: 4)
        XCTAssertEqual(observed, [.idle, .connecting, .connected, .reconnecting(attempt: 1)])
        XCTAssertEqual(sleeper.delays, [.milliseconds(500)])
    }

    func testNoWatchdogWhileMessagesFlowAndPingsEvery15Seconds() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        let connection = try await startConnected(ticks: &ticks)

        for id: Int64 in 2...4 {
            clock.advance(seconds: 5)
            connection.deliver(tradeJSON(id: id))
            _ = try await ticks.nextValue()
            await client.handleTick()
        }

        XCTAssertFalse(connection.isClosed)
        XCTAssertEqual(socket.connections.count, 1)
        try await waitUntil("ping sent") { connection.pingCount == 1 }
    }

    func testRotatesConnectionBeforeTheDailyLimit() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        let connection = try await startConnected(ticks: &ticks)

        clock.advance(by: ReconnectPolicy.standard.maxConnectionAge - .seconds(1))
        connection.deliver(tradeJSON(id: 2))
        _ = try await ticks.nextValue()
        await client.handleTick()
        XCTAssertFalse(connection.isClosed)

        clock.advance(seconds: 1)
        await client.handleTick()

        XCTAssertTrue(connection.isClosed)
        _ = try await socket.connection(1)
        XCTAssertEqual(sleeper.delays, [], "rotation reconnects at once")
    }

    func testServerShutdownReconnectsImmediately() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        var states = client.connectionStates().makeAsyncIterator()
        let connection = try await startConnected(ticks: &ticks)

        try connection.deliverFixture("ws_serverShutdown")

        _ = try await socket.connection(1)
        XCTAssertTrue(connection.isClosed)
        XCTAssertEqual(sleeper.delays, [])
        let observed = try await self.states(&states, count: 4)
        XCTAssertEqual(observed, [.idle, .connecting, .connected, .connecting])
    }

    // MARK: - Backoff and failover

    func testBackoffDoublesAndHostsRotateWhenConnectionsFail() async throws {
        socket.failNext(4)
        await client.start()

        _ = try await socket.connection(4)
        XCTAssertEqual(sleeper.delays, [.milliseconds(500), .seconds(1), .seconds(2), .seconds(4)])
        XCTAssertEqual(socket.connections.map { $0.url.host() }, ["a.test", "b.test", "c.test", "a.test", "b.test"])
    }

    func testBackoffResetsAfterAStableMinute() async throws {
        socket.failNext(2)
        await client.start()
        let third = try await socket.connection(2)
        XCTAssertEqual(sleeper.delays, [.milliseconds(500), .seconds(1)])

        var ticks = client.priceTicks().makeAsyncIterator()
        third.deliver(tradeJSON(id: 1))
        _ = try await ticks.nextValue()
        clock.advance(seconds: 61)
        third.fail()

        _ = try await socket.connection(3)
        XCTAssertEqual(sleeper.delays.last, .milliseconds(500))
    }

    func testBackoffKeepsGrowingForShortLivedConnections() async throws {
        socket.failNext(2)
        await client.start()
        let third = try await socket.connection(2)

        var ticks = client.priceTicks().makeAsyncIterator()
        third.deliver(tradeJSON(id: 1))
        _ = try await ticks.nextValue()
        clock.advance(seconds: 5)
        third.fail()

        _ = try await socket.connection(3)
        XCTAssertEqual(sleeper.delays, [.milliseconds(500), .seconds(1), .seconds(2)])
    }

    // MARK: - Connectivity

    func testGoesOfflineAndReconnectsWhenNetworkReturns() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        var states = client.connectionStates().makeAsyncIterator()
        let connection = try await startConnected(ticks: &ticks)

        network.send(.unavailable)
        try await waitUntil("socket closed") { connection.isClosed }
        let offline = try await self.states(&states, count: 4)
        XCTAssertEqual(offline, [.idle, .connecting, .connected, .offline])
        XCTAssertEqual(socket.connections.count, 1)

        network.send(.available(isExpensive: true, isConstrained: false))
        _ = try await socket.connection(1)
        let reconnecting = try await states.nextValue()
        XCTAssertEqual(reconnecting, .connecting)
        XCTAssertEqual(sleeper.delays, [], "no backoff after an outage")
    }

    // MARK: - Subscriptions

    func testIntervalChangesAreSentAsThrottledSubscriptions() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        let connection = try await startConnected(ticks: &ticks)

        let client = client
        let oneMinute = Task { for await _ in client.candleUpdates(interval: .oneMinute) {} }
        try await waitUntil("1m subscribe") { connection.sent.count == 1 }
        let fiveMinutes = Task { for await _ in client.candleUpdates(interval: .fiveMinutes) {} }
        try await waitUntil("5m subscribe") { connection.sent.count == 2 }
        oneMinute.cancel()
        try await waitUntil("1m unsubscribe") { connection.sent.count == 3 }

        XCTAssertEqual(connection.sent, [
            #"{"id":1,"method":"SUBSCRIBE","params":["btcusdt@kline_1m"]}"#,
            #"{"id":2,"method":"SUBSCRIBE","params":["btcusdt@kline_5m"]}"#,
            #"{"id":3,"method":"UNSUBSCRIBE","params":["btcusdt@kline_1m"]}"#
        ])
        XCTAssertEqual(sleeper.delays, [.milliseconds(250), .milliseconds(250)])

        // A new connection asks for the active intervals in its URL.
        clock.advance(seconds: 11)
        await client.handleTick()
        let next = try await socket.connection(1)
        XCTAssertTrue(next.url.absoluteString.hasSuffix("btcusdt@miniTicker/btcusdt@kline_5m"))
        fiveMinutes.cancel()
    }

    // MARK: - Lifecycle

    func testStopClosesSocketAndPublishesIdle() async throws {
        var ticks = client.priceTicks().makeAsyncIterator()
        var states = client.connectionStates().makeAsyncIterator()
        let connection = try await startConnected(ticks: &ticks)

        await client.stop()

        XCTAssertTrue(connection.isClosed)
        let observed = try await self.states(&states, count: 4)
        XCTAssertEqual(observed, [.idle, .connecting, .connected, .idle])
        XCTAssertEqual(socket.connections.count, 1, "no reconnect after stop")
    }

    func testStoppedClientIsReleased() async throws {
        weak var released: BinanceStreamClient?
        do {
            let local = makeClient()
            released = local
            await local.start()
            let connection = try await socket.connection(0)
            connection.deliver(tradeJSON(id: 1))
            let candles = Task { for await _ in local.candleUpdates(interval: .oneHour) {} }
            try await waitUntil("subscribed") { connection.sent.count == 1 }
            candles.cancel()
            await local.stop()
            await candles.value
        }
        for _ in 0..<400 where released != nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertNil(released)
    }

    func testStartIsIdempotentAndRestartsAfterStop() async throws {
        await client.start()
        await client.start()
        _ = try await socket.connection(0)
        await client.stop()
        XCTAssertEqual(socket.connections.count, 1)

        await client.start()
        _ = try await socket.connection(1)
    }
}
