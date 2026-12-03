import XCTest
@testable import PaperTrader

final class BinanceStreamParsingTests: XCTestCase {
    private let decoder = JSONDecoder()

    private func message(_ fixture: String) throws -> BinanceStreamMessage {
        try decoder.decode(BinanceStreamMessage.self, from: try Fixture.data(fixture))
    }

    func testCombinedURLListsTradeTickerAndKlinesInIntervalOrder() throws {
        let host = try XCTUnwrap(URL(string: "wss://stream.binance.com:9443"))
        let url = BinanceStreamEndpoints.combinedURL(host: host, intervals: [.oneHour, .oneMinute])
        XCTAssertEqual(
            url?.absoluteString,
            "wss://stream.binance.com:9443/stream?streams=btcusdt@trade/btcusdt@miniTicker/btcusdt@kline_1m/btcusdt@kline_1h"
        )
    }

    func testCombinedURLWithoutKlines() throws {
        let host = try XCTUnwrap(URL(string: "wss://data-stream.binance.vision"))
        let url = BinanceStreamEndpoints.combinedURL(host: host, intervals: [])
        XCTAssertEqual(url?.absoluteString, "wss://data-stream.binance.vision/stream?streams=btcusdt@trade/btcusdt@miniTicker")
    }

    func testSubscriptionRequestJSON() throws {
        let request = StreamSubscriptionRequest(method: .subscribe, params: ["btcusdt@kline_5m"], id: 7)
        XCTAssertEqual(try request.jsonText(), #"{"id":7,"method":"SUBSCRIBE","params":["btcusdt@kline_5m"]}"#)
    }

    func testTradeEventMapsToTick() throws {
        guard case .trade(let dto) = try message("ws_trade") else { return XCTFail("Expected a trade") }
        let tick = try BinanceStreamMapper.tick(dto, receivedAt: .seconds(42))

        XCTAssertEqual(tick.tradeId, 6_947_485_740)
        XCTAssertEqual(tick.price, try price("56102.07"))
        XCTAssertEqual(tick.quantity, try btc("0.00226"))
        XCTAssertEqual(tick.tradeTime, Date(millisecondsSince1970: 1_796_286_809_124))
        XCTAssertEqual(tick.receivedAt, .seconds(42))
    }

    func testKlineEventsMapOpenAndClosedCandles() throws {
        guard case .kline(let openDTO) = try message("ws_kline_open"),
              case .kline(let closedDTO) = try message("ws_kline_closed") else { return XCTFail("Expected klines") }
        let open = try BinanceStreamMapper.candle(openDTO)
        let closed = try BinanceStreamMapper.candle(closedDTO)

        XCTAssertEqual(open.interval, .oneMinute)
        XCTAssertFalse(open.isClosed)
        XCTAssertTrue(closed.isClosed)
        XCTAssertEqual(open.openTime, closed.openTime)
        XCTAssertEqual(closed.close, try price("56102.07"))
        XCTAssertEqual(closed.high, try price("56131.88"))
        XCTAssertEqual(closed.volume, try btc("9.8731"))

        var series = CandleSeries()
        series.apply(open)
        series.apply(closed)
        XCTAssertEqual(series.candles, [closed])
    }

    func testMiniTickerComputesChangePercent() throws {
        guard case .miniTicker(let dto) = try message("ws_miniTicker") else { return XCTFail("Expected a mini ticker") }
        let stats = try BinanceStreamMapper.stats(dto)

        XCTAssertEqual(stats.lastPrice, try price("56102.07"))
        XCTAssertEqual(stats.highPrice, try price("60347.48"))
        XCTAssertEqual(stats.lowPrice, try price("55866"))
        XCTAssertEqual(stats.priceChangePercent.rounded(scale: 2, mode: .plain), try dec("-7.02"))
        XCTAssertEqual(stats.updatedAt, Date(millisecondsSince1970: 1_796_286_809_001))
    }

    func testServerShutdownDecodesBareAndWrapped() throws {
        XCTAssertEqual(try message("ws_serverShutdown"), .serverShutdown)
        let wrapped = Data(#"{"stream":"btcusdt@trade","data":{"e":"serverShutdown","E":1}}"#.utf8)
        XCTAssertEqual(try decoder.decode(BinanceStreamMessage.self, from: wrapped), .serverShutdown)
    }

    func testRepliesAndUnknownEventsDecode() throws {
        let reply = Data(#"{"result":null,"id":3}"#.utf8)
        XCTAssertEqual(try decoder.decode(BinanceStreamMessage.self, from: reply), .reply(id: 3))
        let unknown = Data(#"{"stream":"x","data":{"e":"aggTrade","E":1}}"#.utf8)
        XCTAssertEqual(try decoder.decode(BinanceStreamMessage.self, from: unknown), .ignored(eventType: "aggTrade"))
    }

    func testMalformedTradeFailsToDecode() {
        XCTAssertThrowsError(try message("malformed_ws_trade"))
    }

    func testUnknownKlineIntervalFailsMapping() throws {
        let json = #"{"e":"kline","E":1,"k":{"t":0,"T":1,"i":"3d","o":"1","c":"1","h":"1","l":"1","v":"1","x":false}}"#
        guard case .kline(let dto) = try decoder.decode(BinanceStreamMessage.self, from: Data(json.utf8)) else {
            return XCTFail("Expected a kline")
        }
        XCTAssertThrowsError(try BinanceStreamMapper.candle(dto)) { error in
            XCTAssertEqual(error as? MappingError, MappingError(field: "k.i"))
        }
    }

    // MARK: - Sequencer

    func testSequencerDropsDuplicateAndOlderTrades() throws {
        var sequencer = StreamSequencer()
        let ids: [Int64] = [5, 5, 4, 6, 6, 9]
        let accepted = try ids.filter { sequencer.accept(try tick(id: $0)) }
        XCTAssertEqual(accepted, [5, 6, 9])
    }

    func testSequencerOrdersKlinesByOpenTimeThenEventTime() throws {
        var sequencer = StreamSequencer()
        let first = try TestData.candle(minute: 1)
        let second = try TestData.candle(minute: 2)

        XCTAssertTrue(sequencer.accept(second, eventTime: 100))
        XCTAssertFalse(sequencer.accept(first, eventTime: 200), "older candle")
        XCTAssertFalse(sequencer.accept(second, eventTime: 99), "older update of the same candle")
        XCTAssertTrue(sequencer.accept(second, eventTime: 100), "same event time may carry the close")
        XCTAssertTrue(sequencer.accept(second, eventTime: 101))
    }

    private func tick(id: Int64) throws -> PriceTick {
        PriceTick(
            price: try price("100"),
            quantity: try btc("1"),
            tradeId: id,
            tradeTime: TestData.referenceDate,
            receivedAt: .zero
        )
    }
}
