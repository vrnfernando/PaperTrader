import XCTest
@testable import PaperTrader

/// End-to-end REST behaviour: `BinanceRESTDataSource` → `URLSessionHTTPClient` → `URLSession`
/// → `URLProtocolStub`. No request leaves the process.
final class RESTClientTests: XCTestCase {
    private let primary = URL(string: "https://primary.test") ?? URL(fileURLWithPath: "/")
    private let fallback = URL(string: "https://fallback.test") ?? URL(fileURLWithPath: "/")
    private let clock = FixedClock()
    private lazy var sleeper = RecordingSleeper(advancing: clock)
    private let store = InMemoryHostStore()

    override func tearDown() {
        URLProtocolStub.reset()
        super.tearDown()
    }

    // MARK: Happy paths

    func testKlinesDecodeExactlyIntoDecimal() async throws {
        let body = try Fixture.data("klines_1m_500")
        URLProtocolStub.install(sequence: [.response(status: 200, body: body)])
        // Between the newest candle's open and close: that candle is still forming.
        clock.set(now: Date(millisecondsSince1970: 1_796_286_800_000))

        let candles = try await makeSource().candles(interval: .oneMinute, limit: 500, startTime: nil)

        XCTAssertEqual(candles.count, 500)
        let first = try XCTUnwrap(candles.first)
        XCTAssertEqual(first.openTime, Date(millisecondsSince1970: 1_796_256_840_000))
        XCTAssertEqual(first.open, try price("59073.14"))
        XCTAssertEqual(first.high, try price("59100.93"))
        XCTAssertEqual(first.low, try price("59053.35"))
        XCTAssertEqual(first.close, try price("59053.35"))
        XCTAssertEqual(first.volume, try btc("10.66327"))
        XCTAssertTrue(first.isClosed)
        XCTAssertEqual(candles.last?.isClosed, false)
        XCTAssertEqual(try lastQuery(), ["symbol": "BTCUSDT", "interval": "1m", "limit": "500"])
        XCTAssertEqual(URLProtocolStub.requests.first?.url?.path(), "/api/v3/klines")
    }

    func testEmptyKlinesArrayIsNoCandles() async throws {
        URLProtocolStub.install(sequence: [.response(status: 200, body: Data("[]".utf8))])

        let candles = try await makeSource().candles(interval: .oneHour, limit: 10, startTime: nil)

        XCTAssertEqual(candles, [])
    }

    func testBackfillSendsStartTimeInMilliseconds() async throws {
        URLProtocolStub.install(sequence: [.response(status: 200, body: Data("[]".utf8))])

        _ = try await makeSource().candles(
            interval: .fiveMinutes,
            limit: 1_000,
            startTime: Date(millisecondsSince1970: 1_796_256_840_000)
        )

        XCTAssertEqual(try lastQuery()["startTime"], "1796256840000")
    }

    func testTickerAndRulesMapFromFixtures() async throws {
        let ticker = try Fixture.data("ticker24h")
        let tickerPrice = try Fixture.data("tickerPrice")
        let exchangeInfo = try Fixture.data("exchangeInfo")
        URLProtocolStub.install { request in
            switch request.url?.path() {
            case "/api/v3/ticker/24hr": .response(status: 200, body: ticker)
            case "/api/v3/ticker/price": .response(status: 200, body: tickerPrice)
            default: .response(status: 200, body: exchangeInfo)
            }
        }
        let source = makeSource()

        let stats = try await source.stats24h()
        let latest = try await source.latestPrice()
        let rules = try await source.symbolRules()

        XCTAssertEqual(stats.lastPrice, try price("56102.07"))
        XCTAssertEqual(stats.priceChangePercent, try dec("-7.016"))
        XCTAssertEqual(stats.highPrice, try price("60347.48"))
        XCTAssertEqual(stats.lowPrice, try price("55866"))
        XCTAssertEqual(stats.volume, try btc("35747.78021"))
        XCTAssertEqual(latest, try price("56078.21"))
        XCTAssertEqual(rules.tickSize, try dec("0.01"))
        XCTAssertEqual(rules.stepSize, try dec("0.00001"))
        XCTAssertEqual(rules.minQuantity, try btc("0.00001"))
        XCTAssertEqual(rules.maxQuantity, try btc("130.45326529"), "MARKET_LOT_SIZE caps market orders")
        XCTAssertEqual(rules.minNotional, try usd("5"))
        XCTAssertNil(rules.maxNotional, "applyMaxToMarket is false")
    }

    // MARK: 429 rate limit

    func testRateLimitedRequestRetriesAfterRetryAfter() async throws {
        URLProtocolStub.install(sequence: [
            .response(status: 429, headers: ["Retry-After": "3"]),
            .response(status: 200, body: Data("[]".utf8))
        ])

        let candles = try await makeSource().candles(interval: .oneMinute, limit: 5, startTime: nil)

        XCTAssertEqual(candles, [])
        XCTAssertEqual(URLProtocolStub.requests.count, 2)
        XCTAssertEqual(sleeper.delays, [.seconds(3)])
    }

    func testPersistentRateLimitGivesUpAfterThreeAttempts() async {
        URLProtocolStub.install(sequence: [.response(status: 429, headers: ["Retry-After": "3"])])

        await assertThrows(.rateLimited(retryAfter: .seconds(3)))
        XCTAssertEqual(URLProtocolStub.requests.count, 3)
    }

    // MARK: 418 ban

    func testBanStopsAllCallsUntilRetryAfterPasses() async throws {
        URLProtocolStub.install(sequence: [
            .response(status: 418, headers: ["Retry-After": "120"]),
            .response(status: 200, body: Data("[]".utf8))
        ])
        let source = makeSource()
        let bannedUntil = clock.now.addingTimeInterval(120)

        await assertThrows(.ipBanned(until: bannedUntil), source: source)
        await assertThrows(.ipBanned(until: bannedUntil), source: source)
        XCTAssertEqual(URLProtocolStub.requests.count, 1, "No request may be sent during a ban")

        clock.advance(seconds: 121)
        let candles = try await source.candles(interval: .oneMinute, limit: 5, startTime: nil)

        XCTAssertEqual(candles, [])
        XCTAssertEqual(URLProtocolStub.requests.count, 2)
    }

    // MARK: 451 and host failover

    func testRegionRestrictionSwitchesToFallbackHostAndRemembersIt() async throws {
        let primaryHost = primary.host()
        URLProtocolStub.install { request in
            request.url?.host() == primaryHost ? .response(status: 451) : .response(status: 200, body: Data("[]".utf8))
        }
        let source = makeSource()

        _ = try await source.candles(interval: .oneMinute, limit: 5, startTime: nil)
        _ = try await source.candles(interval: .oneMinute, limit: 5, startTime: nil)

        XCTAssertEqual(requestedHosts(), ["primary.test", "fallback.test", "fallback.test"])
        XCTAssertEqual(store.saved, fallback)
        XCTAssertTrue(sleeper.delays.isEmpty, "Failover does not back off")
    }

    func testRememberedHostIsUsedFirstAfterRelaunch() async throws {
        store.save(fallback)
        URLProtocolStub.install(sequence: [.response(status: 200, body: Data("[]".utf8))])

        _ = try await makeSource().candles(interval: .oneMinute, limit: 5, startTime: nil)

        XCTAssertEqual(requestedHosts(), ["fallback.test"])
    }

    func testRegionRestrictedOnEveryHost() async {
        URLProtocolStub.install(sequence: [.response(status: 451)])

        await assertThrows(.regionRestricted)
        XCTAssertEqual(requestedHosts(), ["primary.test", "fallback.test"])
    }

    func testUnreachableHostFailsOver() async throws {
        let primaryHost = primary.host()
        URLProtocolStub.install { request in
            request.url?.host() == primaryHost ? .failure(.cannotConnectToHost) : .response(status: 200, body: Data("[]".utf8))
        }

        _ = try await makeSource().candles(interval: .oneMinute, limit: 5, startTime: nil)

        XCTAssertEqual(requestedHosts(), ["primary.test", "fallback.test"])
    }

    func testEveryHostUnreachable() async {
        URLProtocolStub.install(sequence: [.failure(.cannotFindHost)])

        await assertThrows(.unreachable)
        XCTAssertEqual(URLProtocolStub.requests.count, 2)
    }

    // MARK: 5xx, timeouts, offline

    func testServerErrorGivesUpAfterThreeAttemptsWithGrowingBackoff() async {
        URLProtocolStub.install(sequence: [.response(status: 503)])

        await assertThrows(.server(statusCode: 503))
        XCTAssertEqual(URLProtocolStub.requests.count, 3)
        XCTAssertEqual(sleeper.delays, [.milliseconds(500), .seconds(1)])
    }

    func testServerErrorThenSuccess() async throws {
        URLProtocolStub.install(sequence: [.response(status: 502), .response(status: 200, body: Data("[]".utf8))])

        let candles = try await makeSource().candles(interval: .oneMinute, limit: 5, startTime: nil)

        XCTAssertEqual(candles, [])
        XCTAssertEqual(URLProtocolStub.requests.count, 2)
    }

    func testTimeoutIsRetried() async throws {
        URLProtocolStub.install(sequence: [.failure(.timedOut), .response(status: 200, body: Data("[]".utf8))])

        _ = try await makeSource().candles(interval: .oneMinute, limit: 5, startTime: nil)

        XCTAssertEqual(URLProtocolStub.requests.count, 2)
    }

    func testOfflineFailsImmediately() async {
        URLProtocolStub.install(sequence: [.failure(.notConnectedToInternet)])

        await assertThrows(.offline)
        XCTAssertEqual(URLProtocolStub.requests.count, 1)
    }

    func testClientErrorIsNotRetried() async {
        URLProtocolStub.install(sequence: [.response(status: 400, body: Data(#"{"code":-1100}"#.utf8))])

        await assertThrows(.server(statusCode: 400))
        XCTAssertEqual(URLProtocolStub.requests.count, 1)
    }

    // MARK: Bad payloads

    func testMalformedJSONIsInvalidResponseWithoutRetry() async throws {
        URLProtocolStub.install(sequence: [.response(status: 200, body: try Fixture.data("malformed_truncated"))])

        await assertThrows(.invalidResponse)
        XCTAssertEqual(URLProtocolStub.requests.count, 1)
    }

    func testNonNumericPriceIsInvalidResponse() async throws {
        URLProtocolStub.install(sequence: [.response(status: 200, body: try Fixture.data("malformed_klines_bad_price"))])

        await assertThrows(.invalidResponse)
    }

    func testUnexpectedShapeIsInvalidResponse() async {
        URLProtocolStub.install(sequence: [.response(status: 200, body: Data(#"{"msg":"hello"}"#.utf8))])

        await assertThrows(.invalidResponse)
    }

    // MARK: Pacing and cancellation

    func testHighUsedWeightHoldsNextRequestUntilNextMinute() async throws {
        URLProtocolStub.install(sequence: [
            .response(status: 200, headers: ["X-MBX-USED-WEIGHT-1M": "5000"], body: Data("[]".utf8)),
            .response(status: 200, headers: ["X-MBX-USED-WEIGHT-1M": "2"], body: Data("[]".utf8))
        ])
        let source = makeSource()

        _ = try await source.candles(interval: .oneMinute, limit: 5, startTime: nil)
        XCTAssertTrue(sleeper.delays.isEmpty)
        _ = try await source.candles(interval: .oneMinute, limit: 5, startTime: nil)

        // The reference time is 40 seconds before the next minute boundary.
        XCTAssertEqual(sleeper.delays, [.seconds(40)])
    }

    func testCancellationMidRequest() async throws {
        let started = expectation(description: "request reached the stub")
        URLProtocolStub.install { _ in
            started.fulfill()
            return .hang
        }
        let source = makeSource()

        let task = Task { try await source.candles(interval: .oneMinute, limit: 5, startTime: nil) }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "Got \(error)")
        }
    }

    // MARK: Helpers

    private func makeSource() -> BinanceRESTDataSource {
        let client = URLSessionHTTPClient(
            session: URLSessionHTTPClient.makeSession(protocolClasses: [URLProtocolStub.self]),
            failover: HostFailover(hosts: [primary, fallback], store: store),
            rateLimiter: RateLimiter(clock: clock, sleeper: sleeper),
            sleeper: sleeper,
            jitter: FixedJitter(value: 1),
            clock: clock
        )
        return BinanceRESTDataSource(client: client, clock: clock)
    }

    private func assertThrows(
        _ expected: MarketDataError,
        source: BinanceRESTDataSource? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await (source ?? makeSource()).candles(interval: .oneMinute, limit: 5, startTime: nil)
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? MarketDataError, expected, file: file, line: line)
        }
    }

    private func requestedHosts() -> [String] {
        URLProtocolStub.requests.compactMap { $0.url?.host() }
    }

    private func lastQuery() throws -> [String: String] {
        let url = try XCTUnwrap(URLProtocolStub.requests.last?.url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, last in last })
    }
}
