import XCTest
@testable import PaperTrader

final class NetworkingPrimitivesTests: XCTestCase {
    // MARK: Decimal parsing

    func testAPIDecimalParsingIsExact() throws {
        XCTAssertEqual(Decimal(apiString: "60512.34000000"), try dec("60512.34"))
        XCTAssertEqual(Decimal(apiString: "0.00001000"), try dec("0.00001"))
        XCTAssertEqual(Decimal(apiString: "-7.016"), try dec("-7.016"))
        XCTAssertEqual(Decimal(apiString: "5"), 5)
    }

    func testAPIDecimalParsingRejectsAnythingElse() {
        for text in ["", "-", ".", "1.", ".5", "1.2.3", "1e5", "1,5", " 1", "1.5abc", "abc", "+1", "NaN"] {
            XCTAssertNil(Decimal(apiString: text), text)
        }
    }

    // MARK: Milliseconds

    func testMillisecondsRoundTrip() {
        let date = Date(millisecondsSince1970: 1_796_256_840_123)

        XCTAssertEqual(date.millisecondsSince1970, 1_796_256_840_123)
    }

    // MARK: Retry-After and backoff

    func testRetryAfterParsesSecondsAndHTTPDates() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertEqual(RetryPolicy.retryAfter("30", now: now), .seconds(30))
        XCTAssertEqual(RetryPolicy.retryAfter(" 7 ", now: now), .seconds(7))
        XCTAssertEqual(RetryPolicy.retryAfter("Tue, 14 Nov 2023 22:13:27 GMT", now: now), .seconds(7))
        XCTAssertEqual(RetryPolicy.retryAfter("-5", now: now), .zero)
        XCTAssertNil(RetryPolicy.retryAfter(nil, now: now))
        XCTAssertNil(RetryPolicy.retryAfter("soon", now: now))
    }

    func testBackoffCeilingDoublesUpToCap() {
        let backoff = RetryPolicy.standard.backoff
        let ceilings = (1...8).map { backoff.ceiling(forAttempt: $0) }

        XCTAssertEqual(ceilings, [
            .milliseconds(500), .seconds(1), .seconds(2), .seconds(4),
            .seconds(8), .seconds(16), .seconds(30), .seconds(30)
        ])
        XCTAssertEqual(backoff.ceiling(forAttempt: 10_000), .seconds(30))
    }

    func testBackoffUsesFullJitter() {
        let backoff = ExponentialBackoff(base: .seconds(1), cap: .seconds(30))

        XCTAssertEqual(backoff.delay(forAttempt: 3, jitter: FixedJitter(value: 0)), .zero)
        XCTAssertEqual(backoff.delay(forAttempt: 3, jitter: FixedJitter(value: 0.5)), .seconds(2))
        XCTAssertEqual(backoff.delay(forAttempt: 3, jitter: FixedJitter(value: 1)), .seconds(4))
        XCTAssertEqual(backoff.delay(forAttempt: 3, jitter: FixedJitter(value: 7)), .seconds(4))
    }

    // MARK: Endpoints

    func testKlinesEndpointClampsLimitAndUsesIntervalCode() throws {
        let host = try XCTUnwrap(URL(string: "https://api.binance.com"))

        let large = BinanceEndpoints.klines(interval: .fourHours, limit: 5_000)
        let small = BinanceEndpoints.klines(interval: .oneDay, limit: 0)

        XCTAssertEqual(
            large.url(on: host)?.absoluteString,
            "https://api.binance.com/api/v3/klines?symbol=BTCUSDT&interval=4h&limit=1000"
        )
        XCTAssertEqual(small.queryItems.first { $0.name == "limit" }?.value, "1")
        XCTAssertEqual(large.weight, 2)
        XCTAssertEqual(BinanceEndpoints.exchangeInfo().weight, 20)
    }

    func testRESTHostsArePrimaryThenMarketDataThenNumbered() {
        XCTAssertEqual(BinanceEndpoints.restHosts.map { $0.host() ?? "" }, [
            "api.binance.com", "data-api.binance.vision",
            "api1.binance.com", "api2.binance.com", "api3.binance.com", "api4.binance.com"
        ])
    }

    // MARK: Host failover

    func testFailoverStartsAtStoredHostAndWrapsAround() async throws {
        let hosts = try ["https://a.test", "https://b.test", "https://c.test"].map { try XCTUnwrap(URL(string: $0)) }
        let failover = HostFailover(hosts: hosts, store: InMemoryHostStore(hosts[1]))

        let first = await failover.host(excluding: [])
        let second = await failover.host(excluding: [hosts[1]])
        let third = await failover.host(excluding: [hosts[1], hosts[2]])
        let none = await failover.host(excluding: Set(hosts))

        XCTAssertEqual(first, hosts[1])
        XCTAssertEqual(second, hosts[2])
        XCTAssertEqual(third, hosts[0])
        XCTAssertNil(none)
    }

    func testFailoverIgnoresUnknownStoredHost() async throws {
        let hosts = try ["https://a.test", "https://b.test"].map { try XCTUnwrap(URL(string: $0)) }
        let failover = HostFailover(hosts: hosts, store: InMemoryHostStore(URL(string: "https://gone.test")))

        let current = await failover.current

        XCTAssertEqual(current, hosts[0])
    }
}
