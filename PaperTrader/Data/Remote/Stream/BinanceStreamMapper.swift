import Foundation

/// Converts stream event DTOs to domain types.
enum BinanceStreamMapper {
    static func tick(_ dto: TradeEventDTO, receivedAt: Duration) throws(MappingError) -> PriceTick {
        PriceTick(
            price: try BinanceMapper.price(dto.price, field: "p"),
            quantity: try BinanceMapper.amount(dto.quantity, field: "q"),
            tradeId: dto.tradeId,
            tradeTime: Date(millisecondsSince1970: dto.tradeTime),
            receivedAt: receivedAt
        )
    }

    static func candle(_ dto: KlineEventDTO) throws(MappingError) -> Candle {
        let kline = dto.kline
        guard let interval = CandleInterval(rawValue: kline.interval) else { throw MappingError(field: "k.i") }
        return Candle(
            interval: interval,
            openTime: Date(millisecondsSince1970: kline.openTime),
            closeTime: Date(millisecondsSince1970: kline.closeTime),
            open: try BinanceMapper.price(kline.open, field: "k.o"),
            high: try BinanceMapper.price(kline.high, field: "k.h"),
            low: try BinanceMapper.price(kline.low, field: "k.l"),
            close: try BinanceMapper.price(kline.close, field: "k.c"),
            volume: try BinanceMapper.amount(kline.volume, field: "k.v"),
            isClosed: kline.isClosed
        )
    }

    /// The mini ticker has no change field, so it is computed as `(close − open) / open × 100`.
    static func stats(_ dto: MiniTickerEventDTO) throws(MappingError) -> MarketStats {
        let open = try BinanceMapper.price(dto.open, field: "o")
        let close = try BinanceMapper.price(dto.close, field: "c")
        return MarketStats(
            lastPrice: close,
            priceChangePercent: (close.value - open.value) / open.value * 100,
            highPrice: try BinanceMapper.price(dto.high, field: "h"),
            lowPrice: try BinanceMapper.price(dto.low, field: "l"),
            volume: try BinanceMapper.amount(dto.volume, field: "v"),
            updatedAt: Date(millisecondsSince1970: dto.eventTime)
        )
    }
}

/// Drops duplicate and out-of-order stream events.
///
/// Trade ids rise strictly, so a tick is kept only when its id is above the last one kept; this
/// also removes replays after a reconnect. Kline updates are ordered by open time, then by event
/// time within one candle.
struct StreamSequencer: Sendable {
    private struct KlineMark: Sendable {
        let openTime: Date
        let eventTime: Int64
    }

    private var lastTradeId: Int64?
    private var lastKline: [CandleInterval: KlineMark] = [:]

    mutating func accept(_ tick: PriceTick) -> Bool {
        if let lastTradeId, tick.tradeId <= lastTradeId { return false }
        lastTradeId = tick.tradeId
        return true
    }

    mutating func accept(_ candle: Candle, eventTime: Int64) -> Bool {
        if let last = lastKline[candle.interval] {
            if candle.openTime < last.openTime { return false }
            if candle.openTime == last.openTime, eventTime < last.eventTime { return false }
        }
        lastKline[candle.interval] = KlineMark(openTime: candle.openTime, eventTime: eventTime)
        return true
    }
}
