import SwiftData
import XCTest
@testable import PaperTrader

final class MarketCacheTests: XCTestCase {
    /// A remote source answering from canned values, or failing with `error`.
    private final class StubRemote: MarketDataRemoteSource {
        private struct State {
            var candles: [Candle] = []
            var rules: SymbolRules?
            var error: MarketDataError?
        }

        private let state = Locked(State())

        func set(candles: [Candle] = [], rules: SymbolRules? = nil, error: MarketDataError? = nil) {
            state.withLock { $0 = State(candles: candles, rules: rules, error: error) }
        }

        func candles(interval _: CandleInterval, limit _: Int, startTime _: Date?) async throws -> [Candle] {
            let current = state.current
            if let error = current.error { throw error }
            return current.candles
        }

        func stats24h() async throws -> MarketStats { throw MarketDataError.offline }
        func latestPrice() async throws -> Price { throw MarketDataError.offline }

        func symbolRules() async throws -> SymbolRules {
            let current = state.current
            if let error = current.error { throw error }
            guard let rules = current.rules else { throw MarketDataError.invalidResponse }
            return rules
        }
    }

    // swiftlint:disable:next implicitly_unwrapped_optional
    private var container: ModelContainer!
    private let clock = FixedClock()
    private let remote = StubRemote()
    private lazy var cache = MarketCacheStore(modelContainer: container)

    override func setUpWithError() throws {
        container = try PersistenceStack.makeContainer(inMemory: true)
    }

    private func repository(bundled: SymbolRules? = nil) -> BinanceMarketDataRepository {
        BinanceMarketDataRepository(remote: remote, cache: cache, clock: clock, bundledRules: { bundled })
    }

    private func candles(_ count: Int, interval: CandleInterval = .oneMinute) throws -> [Candle] {
        try (0..<count).map {
            try TestData.candle(minute: $0, close: "\(100 + $0).25", interval: interval, isClosed: $0 < count - 1)
        }
    }

    // MARK: - Backfill

    func testBackfillMergesIntoTheCacheByOpenTime() async throws {
        let original = try candles(5)
        try await cache.saveCandles(original, interval: .oneMinute, at: TestData.referenceDate)
        // The exchange returns the formerly forming candle (minute 4, now closed) and two new ones.
        let fill = try (4...6).map { try TestData.candle(minute: $0, close: "200") }
        remote.set(candles: fill)

        let returned = try await repository().candles(interval: .oneMinute, since: original[4].openTime, limit: 1_000)

        XCTAssertEqual(returned, fill)
        let cached = try await cache.cachedCandles(interval: .oneMinute)
        XCTAssertEqual(cached?.candles.count, 7)
        XCTAssertEqual(cached?.candles[4], fill[0])
        XCTAssertEqual(Set(cached?.candles.map(\.openTime) ?? []).count, 7)
    }

    // MARK: - Candle cache

    func testCandleCacheRoundTripsExactly() async throws {
        let original = try candles(10)
        try await cache.saveCandles(original, interval: .oneMinute, at: TestData.referenceDate)

        let cached = try await MarketCacheStore(modelContainer: container).cachedCandles(interval: .oneMinute)
        XCTAssertEqual(cached?.candles, original)
        XCTAssertEqual(cached?.updatedAt, TestData.referenceDate)
        let other = try await cache.cachedCandles(interval: .fiveMinutes)
        XCTAssertNil(other)
    }

    func testCandleCacheKeepsTheNewestThousand() async throws {
        let original = try candles(1_200)
        try await cache.saveCandles(original, interval: .oneMinute, at: TestData.referenceDate)

        let cached = try await cache.cachedCandles(interval: .oneMinute)
        XCTAssertEqual(cached?.candles.count, 1_000)
        XCTAssertEqual(cached?.candles.first, original[200])
        XCTAssertEqual(cached?.candles.last, original.last)
    }

    func testSavingAgainReplacesTheIntervalsCache() async throws {
        try await cache.saveCandles(try candles(5), interval: .oneMinute, at: TestData.referenceDate)
        let newer = Array(try candles(8).suffix(3))
        try await cache.saveCandles(newer, interval: .oneMinute, at: TestData.referenceDate.addingTimeInterval(60))

        let cached = try await cache.cachedCandles(interval: .oneMinute)
        XCTAssertEqual(cached?.candles, newer)
        let rows = try ModelContext(container).fetchCount(FetchDescriptor<CandleCacheRecord>())
        XCTAssertEqual(rows, 1)
    }

    func testRepositoryCachesFetchedCandles() async throws {
        let fetched = try candles(3, interval: .oneHour)
        remote.set(candles: fetched)

        let result = try await repository().historicalCandles(interval: .oneHour, limit: 3)
        let cached = await repository().cachedCandles(interval: .oneHour)

        XCTAssertEqual(result, fetched)
        XCTAssertEqual(cached?.candles, fetched)
        XCTAssertEqual(cached?.updatedAt, clock.now)
    }

    func testRepositoryFailureLeavesCacheReadable() async throws {
        remote.set(candles: try candles(3))
        _ = try await repository().historicalCandles(interval: .oneMinute, limit: 3)
        remote.set(error: .offline)

        do {
            _ = try await repository().historicalCandles(interval: .oneMinute, limit: 3)
            XCTFail("Expected offline")
        } catch {
            XCTAssertEqual(error as? MarketDataError, .offline)
        }
        let cached = await repository().cachedCandles(interval: .oneMinute)
        XCTAssertEqual(cached?.candles.count, 3)
    }

    // MARK: - Rules

    func testRulesRoundTripWithAndWithoutMaxNotional() async throws {
        let rules = try TestData.btcusdtRules()
        let capped = SymbolRules(
            symbol: "ETHUSDT",
            tickSize: try dec("0.01"),
            minQuantity: try btc("0.0001"),
            maxQuantity: try btc("9000"),
            stepSize: try dec("0.0001"),
            minNotional: try usd("5"),
            maxNotional: try usd("9000000")
        )
        try await cache.saveRules(rules, at: TestData.referenceDate)
        try await cache.saveRules(capped, at: TestData.referenceDate)
        try await cache.saveRules(rules, at: TestData.referenceDate)

        let storedRules = try await cache.cachedRules(symbol: rules.symbol)
        let storedCapped = try await cache.cachedRules(symbol: "ETHUSDT")
        XCTAssertEqual(storedRules, rules)
        XCTAssertEqual(storedCapped, capped)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<SymbolRulesRecord>()), 2)
    }

    func testRulesFallBackToCacheThenBundle() async throws {
        let fresh = try TestData.btcusdtRules()
        let bundled = try XCTUnwrap(BundledSymbolRules.load())

        remote.set(error: .offline)
        let fromBundle = try await repository(bundled: bundled).symbolRules()
        XCTAssertEqual(fromBundle, bundled)

        remote.set(rules: fresh)
        _ = try await repository(bundled: bundled).symbolRules()
        remote.set(error: .unreachable)
        let fromCache = try await repository(bundled: bundled).symbolRules()
        XCTAssertEqual(fromCache, fresh)
    }

    func testRulesErrorSurfacesWithNoFallback() async throws {
        remote.set(error: .regionRestricted)
        do {
            _ = try await repository(bundled: nil).symbolRules()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? MarketDataError, .regionRestricted)
        }
    }

    func testBundledRulesShipWithTheApp() throws {
        let rules = try XCTUnwrap(BundledSymbolRules.load())
        XCTAssertEqual(rules.symbol, "BTCUSDT")
        XCTAssertGreaterThan(rules.stepSize, 0)
        XCTAssertGreaterThan(rules.minNotional, .zero)
    }
}
