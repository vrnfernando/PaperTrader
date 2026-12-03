import XCTest
@testable import PaperTrader

final class CandleSeriesTests: XCTestCase {
    func testInitSortsAndDeduplicatesByOpenTime() throws {
        let series = CandleSeries([
            try TestData.candle(minute: 2),
            try TestData.candle(minute: 0),
            try TestData.candle(minute: 1, close: "100"),
            try TestData.candle(minute: 1, close: "101")
        ])

        XCTAssertEqual(minutes(series), [0, 1, 2])
        XCTAssertEqual(series.candles[1].close, try price("101"))
    }

    func testApplyUpdatesTheFormingCandle() throws {
        var series = CandleSeries([try TestData.candle(minute: 0), try TestData.candle(minute: 1, isClosed: false)])

        series.apply(try TestData.candle(minute: 1, close: "105", isClosed: false))
        series.apply(try TestData.candle(minute: 1, close: "106", isClosed: true))

        XCTAssertEqual(minutes(series), [0, 1])
        XCTAssertEqual(series.candles.last?.close, try price("106"))
        XCTAssertEqual(series.candles.last?.isClosed, true)
    }

    func testApplyAppendsANewCandle() throws {
        var series = CandleSeries([try TestData.candle(minute: 0)])

        series.apply(try TestData.candle(minute: 1, isClosed: false))

        XCTAssertEqual(minutes(series), [0, 1])
        XCTAssertEqual(series.lastOpenTime, try TestData.candle(minute: 1).openTime)
    }

    func testApplyOnEmptySeries() throws {
        var series = CandleSeries()

        series.apply(try TestData.candle(minute: 5))

        XCTAssertEqual(minutes(series), [5])
    }

    func testOutOfOrderUpdateIsInsertedInPlace() throws {
        var series = CandleSeries([try TestData.candle(minute: 0), try TestData.candle(minute: 2)])

        series.apply(try TestData.candle(minute: 1))

        XCTAssertEqual(minutes(series), [0, 1, 2])
    }

    func testBackfillMergeLeavesNoDuplicatesOrGaps() throws {
        var series = CandleSeries(try (0...9).map { try TestData.candle(minute: $0) })

        series.merge(try (8...12).map { try TestData.candle(minute: $0, close: "200") })

        XCTAssertEqual(minutes(series), Array(0...12))
        XCTAssertEqual(series.candles[8].close, try price("200"))
        XCTAssertEqual(series.candles[7].close, try price("100"))
    }

    func testCapacityTrimsOldestCandles() throws {
        var series = CandleSeries(try (0..<5).map { try TestData.candle(minute: $0) }, capacity: 3)
        XCTAssertEqual(minutes(series), [2, 3, 4])

        series.apply(try TestData.candle(minute: 5))
        XCTAssertEqual(minutes(series), [3, 4, 5])

        series.merge([try TestData.candle(minute: 6), try TestData.candle(minute: 7)])
        XCTAssertEqual(minutes(series), [5, 6, 7])
    }

    func testDefaultCapacityIsOneThousand() throws {
        let series = CandleSeries(try (0..<1_005).map { try TestData.candle(minute: $0) })

        XCTAssertEqual(series.candles.count, 1_000)
        XCTAssertEqual(minutes(series).first, 5)
    }

    private func minutes(_ series: CandleSeries) -> [Int] {
        series.candles.map { Int($0.openTime.timeIntervalSince(TestData.referenceDate) / 60) }
    }
}
