import Foundation

/// A DTO field that is missing or not a valid value.
struct MappingError: Error, Hashable, Sendable {
    let field: String
}

/// Converts Binance DTOs to domain types. Numbers are parsed from strings as `Decimal`.
enum BinanceMapper {
    /// `now` decides whether the newest candle is still forming.
    static func candle(_ dto: KlineDTO, interval: CandleInterval, now: Date) throws(MappingError) -> Candle {
        let closeTime = Date(millisecondsSince1970: dto.closeTime)
        return Candle(
            interval: interval,
            openTime: Date(millisecondsSince1970: dto.openTime),
            closeTime: closeTime,
            open: try price(dto.open, field: "open"),
            high: try price(dto.high, field: "high"),
            low: try price(dto.low, field: "low"),
            close: try price(dto.close, field: "close"),
            volume: try amount(dto.volume, field: "volume"),
            isClosed: closeTime < now
        )
    }

    static func stats(_ dto: Ticker24hDTO) throws(MappingError) -> MarketStats {
        MarketStats(
            lastPrice: try price(dto.lastPrice, field: "lastPrice"),
            priceChangePercent: try decimal(dto.priceChangePercent, field: "priceChangePercent"),
            highPrice: try price(dto.highPrice, field: "highPrice"),
            lowPrice: try price(dto.lowPrice, field: "lowPrice"),
            volume: try amount(dto.volume, field: "volume"),
            updatedAt: Date(millisecondsSince1970: dto.closeTime)
        )
    }

    static func price(_ dto: TickerPriceDTO) throws(MappingError) -> Price {
        try price(dto.price, field: "price")
    }

    /// Reads `PRICE_FILTER`, `LOT_SIZE`, `MARKET_LOT_SIZE` and `NOTIONAL` (or legacy `MIN_NOTIONAL`).
    ///
    /// Market orders on Binance must also satisfy `MARKET_LOT_SIZE`, so its limits tighten
    /// `LOT_SIZE` where they are non-zero. A `NOTIONAL` bound applies only when its
    /// `applyMinToMarket` / `applyMaxToMarket` flag allows it for market orders.
    static func rules(_ dto: ExchangeInfoDTO, symbol: String) throws(MappingError) -> SymbolRules {
        guard let info = dto.symbols.first(where: { $0.symbol == symbol }) else { throw MappingError(field: "symbols") }
        let filters = Dictionary(info.filters.map { ($0.filterType, $0) }, uniquingKeysWith: { first, _ in first })

        guard let priceFilter = filters["PRICE_FILTER"] else { throw MappingError(field: "PRICE_FILTER") }
        guard let lotSize = filters["LOT_SIZE"] else { throw MappingError(field: "LOT_SIZE") }
        let tickSize = try decimal(priceFilter.tickSize, field: "tickSize")
        let stepSize = try decimal(lotSize.stepSize, field: "stepSize")
        var minQuantity = try amount(lotSize.minQty, field: "minQty")
        var maxQuantity = try amount(lotSize.maxQty, field: "maxQty")

        if let market = filters["MARKET_LOT_SIZE"] {
            let marketMin = try amount(market.minQty, field: "MARKET_LOT_SIZE.minQty")
            let marketMax = try amount(market.maxQty, field: "MARKET_LOT_SIZE.maxQty")
            minQuantity = max(minQuantity, marketMin)
            if !marketMax.isZero { maxQuantity = min(maxQuantity, marketMax) }
        }

        let (minNotional, maxNotional) = try notional(filters)
        return SymbolRules(
            symbol: symbol,
            tickSize: tickSize,
            minQuantity: minQuantity,
            maxQuantity: maxQuantity,
            stepSize: stepSize,
            minNotional: minNotional,
            maxNotional: maxNotional
        )
    }

    private static func notional(_ filters: [String: ExchangeInfoDTO.Filter]) throws(MappingError) -> (Money, Money?) {
        if let filter = filters["NOTIONAL"] {
            let minimum = filter.applyMinToMarket ? Money(try decimal(filter.minNotional, field: "minNotional")) : .zero
            let maximum = filter.applyMaxToMarket ? Money(try decimal(filter.maxNotional, field: "maxNotional")) : nil
            return (minimum, maximum)
        }
        if let legacy = filters["MIN_NOTIONAL"] {
            return (Money(try decimal(legacy.minNotional, field: "minNotional")), nil)
        }
        throw MappingError(field: "NOTIONAL")
    }

    private static func decimal(_ text: String?, field: String) throws(MappingError) -> Decimal {
        guard let text, let value = Decimal(apiString: text) else { throw MappingError(field: field) }
        return value
    }

    private static func price(_ text: String, field: String) throws(MappingError) -> Price {
        guard let value = Price(try decimal(text, field: field)) else { throw MappingError(field: field) }
        return value
    }

    private static func amount(_ text: String?, field: String) throws(MappingError) -> BTCAmount {
        guard let value = BTCAmount(try decimal(text, field: field)) else { throw MappingError(field: field) }
        return value
    }
}
