import XCTest
@testable import PaperTrader

final class BinanceMapperTests: XCTestCase {
    func testLegacyMinNotionalFilter() throws {
        let rules = try BinanceMapper.rules(try exchangeInfo(filters: """
            {"filterType":"PRICE_FILTER","tickSize":"0.01000000"},
            {"filterType":"LOT_SIZE","minQty":"0.00010000","maxQty":"100.00000000","stepSize":"0.00010000"},
            {"filterType":"MIN_NOTIONAL","minNotional":"10.00000000"}
            """), symbol: "BTCUSDT")

        XCTAssertEqual(rules.minNotional, try usd("10"))
        XCTAssertNil(rules.maxNotional)
        XCTAssertEqual(rules.maxQuantity, try btc("100"))
    }

    func testNotionalFlagsControlMarketOrders() throws {
        let rules = try BinanceMapper.rules(try exchangeInfo(filters: """
            {"filterType":"PRICE_FILTER","tickSize":"0.01"},
            {"filterType":"LOT_SIZE","minQty":"0.00001","maxQty":"9000","stepSize":"0.00001"},
            {"filterType":"NOTIONAL","minNotional":"5","applyMinToMarket":false,"maxNotional":"1000","applyMaxToMarket":true}
            """), symbol: "BTCUSDT")

        XCTAssertEqual(rules.minNotional, .zero)
        XCTAssertEqual(rules.maxNotional, try usd("1000"))
    }

    func testMarketLotSizeTightensLotSize() throws {
        let rules = try BinanceMapper.rules(try exchangeInfo(filters: """
            {"filterType":"PRICE_FILTER","tickSize":"0.01"},
            {"filterType":"LOT_SIZE","minQty":"0.00001","maxQty":"9000","stepSize":"0.00001"},
            {"filterType":"MARKET_LOT_SIZE","minQty":"0.001","maxQty":"50","stepSize":"0"},
            {"filterType":"NOTIONAL","minNotional":"5"}
            """), symbol: "BTCUSDT")

        XCTAssertEqual(rules.minQuantity, try btc("0.001"))
        XCTAssertEqual(rules.maxQuantity, try btc("50"))
    }

    func testMissingLotSizeIsAMappingError() throws {
        let dto = try exchangeInfo(filters: #"{"filterType":"PRICE_FILTER","tickSize":"0.01"}"#)

        XCTAssertThrowsError(try BinanceMapper.rules(dto, symbol: "BTCUSDT")) { error in
            XCTAssertEqual(error as? MappingError, MappingError(field: "LOT_SIZE"))
        }
    }

    func testUnknownSymbolIsAMappingError() throws {
        let dto = try exchangeInfo(filters: #"{"filterType":"PRICE_FILTER","tickSize":"0.01"}"#)

        XCTAssertThrowsError(try BinanceMapper.rules(dto, symbol: "ETHUSDT"))
    }

    func testZeroPriceInCandleIsRejected() throws {
        let json = #"[1796256840000,"0","1","1","1","1",1796256899999,"0",0,"0","0","0"]"#
        let dto = try JSONDecoder().decode(KlineDTO.self, from: Data(json.utf8))

        XCTAssertThrowsError(try BinanceMapper.candle(dto, interval: .oneMinute, now: TestData.referenceDate)) { error in
            XCTAssertEqual(error as? MappingError, MappingError(field: "open"))
        }
    }

    func testNetworkErrorsMapToMarketDataErrors() {
        let until = TestData.referenceDate
        let pairs: [(NetworkError, MarketDataError)] = [
            (.offline, .offline),
            (.timeout, .timeout),
            (.unreachable, .unreachable),
            (.rateLimited(retryAfter: .seconds(2)), .rateLimited(retryAfter: .seconds(2))),
            (.banned(until: until), .ipBanned(until: until)),
            (.regionRestricted, .regionRestricted),
            (.http(statusCode: 503), .server(statusCode: 503)),
            (.decoding, .invalidResponse),
            (.invalidRequest, .invalidResponse)
        ]

        for (network, expected) in pairs {
            XCTAssertEqual(MarketDataError(network), expected, "\(network)")
        }
    }

    func testUserMessagesAreNonEmptyAndNeverMentionUSDT() {
        let errors: [MarketDataError] = [
            .rateLimited(retryAfter: nil), .ipBanned(until: TestData.referenceDate), .regionRestricted,
            .offline, .timeout, .unreachable, .server(statusCode: 500), .invalidResponse
        ]

        for error in errors {
            XCTAssertFalse(error.userMessage.isEmpty, "\(error)")
            XCTAssertFalse(error.userMessage.contains("USDT"), "\(error)")
        }
        XCTAssertTrue(MarketDataError.ipBanned(until: TestData.referenceDate).isBlocking)
        XCTAssertTrue(MarketDataError.regionRestricted.isBlocking)
        XCTAssertFalse(MarketDataError.offline.isBlocking)
    }

    private func exchangeInfo(filters: String) throws -> ExchangeInfoDTO {
        let json = #"{"symbols":[{"symbol":"BTCUSDT","filters":["# + filters + "]}]}"
        return try JSONDecoder().decode(ExchangeInfoDTO.self, from: Data(json.utf8))
    }
}
