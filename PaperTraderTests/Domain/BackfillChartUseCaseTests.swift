import XCTest
@testable import PaperTrader

final class BackfillChartUseCaseTests: XCTestCase {
    private let repository = MockMarketDataRepository()
    private let clock = FixedClock()

    private var useCase: DefaultBackfillChartUseCase {
        DefaultBackfillChartUseCase(repository: repository, clock: clock, historyLimit: 500)
    }

    func testShortGapFetchesFromTheLastOpenTimeAndMerges() async throws {
        let last = TestData.referenceDate
        clock.advance(seconds: 10 * 60)
        let fill = try (0...10).map { try TestData.candle(minute: $0, close: "200") }
        repository.state.withLock { $0.backfillOutcome = .success(fill) }

        let backfill = try await useCase.execute(interval: .oneMinute, lastOpenTime: last)

        XCTAssertEqual(backfill, ChartBackfill(kind: .merge, candles: fill))
        XCTAssertEqual(repository.state.current.backfillRequests.map(\.since), [last])
        XCTAssertTrue(repository.state.current.requests.isEmpty)
    }

    func testNoChartYetLoadsAFreshHistory() async throws {
        let history = try (0..<3).map { try TestData.candle(minute: $0) }
        repository.state.withLock { $0.candlesOutcome = .success(history) }

        let backfill = try await useCase.execute(interval: .oneMinute, lastOpenTime: nil)

        XCTAssertEqual(backfill, ChartBackfill(kind: .replace, candles: history))
        XCTAssertEqual(repository.state.current.requests.map(\.limit), [500])
    }

    func testGapLongerThanOnePageReplacesTheSeriesSoNoHoleRemains() async throws {
        let last = TestData.referenceDate
        clock.advance(seconds: 1_000 * 60)
        repository.state.withLock { $0.candlesOutcome = .success([]) }

        let backfill = try await useCase.execute(interval: .oneMinute, lastOpenTime: last)

        XCTAssertEqual(backfill.kind, .replace)
        XCTAssertTrue(repository.state.current.backfillRequests.isEmpty)
    }

    func testMergingReplacesByOpenTimeWithoutDuplicates() throws {
        let series = CandleSeries(try (0..<3).map { try TestData.candle(minute: $0, close: "100") })
        let fill = try (2..<5).map { try TestData.candle(minute: $0, close: "150") }

        let merged = ChartBackfill(kind: .merge, candles: fill).applied(to: series)

        XCTAssertEqual(merged.candles.count, 5)
        XCTAssertEqual(merged.candles.map(\.close), try ["100", "100", "150", "150", "150"].map { try price($0) })
        XCTAssertEqual(ChartBackfill(kind: .replace, candles: fill).applied(to: series).candles, fill)
    }
}
