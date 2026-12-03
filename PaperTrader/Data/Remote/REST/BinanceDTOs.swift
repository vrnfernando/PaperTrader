import Foundation

/// One kline: a 12-element JSON array mixing numbers and strings.
/// `[openTime, open, high, low, close, volume, closeTime, quoteVolume, trades, …]`.
/// Prices and volumes stay strings until the mapper parses them as `Decimal`.
struct KlineDTO: Decodable, Hashable, Sendable {
    let openTime: Int64
    let open: String
    let high: String
    let low: String
    let close: String
    let volume: String
    let closeTime: Int64

    init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        openTime = try container.decode(Int64.self)
        open = try container.decode(String.self)
        high = try container.decode(String.self)
        low = try container.decode(String.self)
        close = try container.decode(String.self)
        volume = try container.decode(String.self)
        closeTime = try container.decode(Int64.self)
        // The remaining fields (quote volume, trade count, taker volumes) are not used.
    }
}

/// `GET /api/v3/ticker/24hr` for one symbol.
struct Ticker24hDTO: Decodable, Hashable, Sendable {
    let symbol: String
    let lastPrice: String
    let priceChangePercent: String
    let highPrice: String
    let lowPrice: String
    let volume: String
    let closeTime: Int64
}

/// `GET /api/v3/ticker/price` for one symbol.
struct TickerPriceDTO: Decodable, Hashable, Sendable {
    let symbol: String
    let price: String
}

/// `GET /api/v3/exchangeInfo`, reduced to the filters the engine enforces.
struct ExchangeInfoDTO: Decodable, Hashable, Sendable {
    struct Symbol: Decodable, Hashable, Sendable {
        let symbol: String
        let filters: [Filter]
    }

    /// Filters share one shape; each type fills only its own fields. Unknown types are kept and
    /// ignored by the mapper.
    struct Filter: Decodable, Hashable, Sendable {
        let filterType: String
        let tickSize: String?
        let minQty: String?
        let maxQty: String?
        let stepSize: String?
        let minNotional: String?
        let maxNotional: String?
        /// Binance's default when absent: the minimum applies to market orders.
        let applyMinToMarket: Bool
        /// Binance's default when absent: the maximum does not apply to market orders.
        let applyMaxToMarket: Bool

        private enum CodingKeys: String, CodingKey {
            case filterType, tickSize, minQty, maxQty, stepSize, minNotional, maxNotional
            case applyMinToMarket, applyMaxToMarket
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            filterType = try container.decode(String.self, forKey: .filterType)
            tickSize = try container.decodeIfPresent(String.self, forKey: .tickSize)
            minQty = try container.decodeIfPresent(String.self, forKey: .minQty)
            maxQty = try container.decodeIfPresent(String.self, forKey: .maxQty)
            stepSize = try container.decodeIfPresent(String.self, forKey: .stepSize)
            minNotional = try container.decodeIfPresent(String.self, forKey: .minNotional)
            maxNotional = try container.decodeIfPresent(String.self, forKey: .maxNotional)
            applyMinToMarket = try container.decodeIfPresent(Bool.self, forKey: .applyMinToMarket) ?? true
            applyMaxToMarket = try container.decodeIfPresent(Bool.self, forKey: .applyMaxToMarket) ?? false
        }
    }

    let symbols: [Symbol]
}
