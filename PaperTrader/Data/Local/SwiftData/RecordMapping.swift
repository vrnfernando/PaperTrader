import Foundation

/// Converts between domain values and the strings stored in SwiftData records.
enum StoredDecimal {
    /// `Decimal.description` is locale-independent and exact (no exponent, no rounding).
    static func text(_ value: Decimal) -> String {
        value.description
    }

    static func decimal(_ text: String, field: String) throws(PersistenceError) -> Decimal {
        guard let value = Decimal(apiString: text) else { throw .corruptRecord(field: field) }
        return value
    }

    static func money(_ text: String, field: String) throws(PersistenceError) -> Money {
        Money(try decimal(text, field: field))
    }

    static func amount(_ text: String, field: String) throws(PersistenceError) -> BTCAmount {
        guard let value = BTCAmount(try decimal(text, field: field)) else { throw .corruptRecord(field: field) }
        return value
    }

    static func price(_ text: String, field: String) throws(PersistenceError) -> Price {
        guard let value = Price(try decimal(text, field: field)) else { throw .corruptRecord(field: field) }
        return value
    }

    static func wallet(usd: String, btc: String) throws(PersistenceError) -> Wallet {
        guard let wallet = Wallet(usd: try money(usd, field: "usd"), btc: try amount(btc, field: "btc")) else {
            throw .corruptRecord(field: "usd")
        }
        return wallet
    }
}

extension TradeRecord {
    convenience init(_ trade: Trade, sequence: Int64) {
        self.init(
            id: trade.id,
            clientOrderId: trade.clientOrderId,
            side: trade.side.rawValue,
            price: StoredDecimal.text(trade.price.value),
            btcQuantity: StoredDecimal.text(trade.btcQuantity.value),
            usdNotional: StoredDecimal.text(trade.usdNotional.amount),
            fee: StoredDecimal.text(trade.fee.amount),
            executedAt: trade.executedAt,
            priceSourceTradeId: trade.priceSourceTradeId,
            usdBalanceAfter: StoredDecimal.text(trade.usdBalanceAfter.amount),
            btcBalanceAfter: StoredDecimal.text(trade.btcBalanceAfter.value),
            sequence: sequence
        )
    }

    func trade() throws(PersistenceError) -> Trade {
        guard let side = OrderSide(rawValue: side) else { throw .corruptRecord(field: "side") }
        return Trade(
            id: id,
            clientOrderId: clientOrderId,
            side: side,
            price: try StoredDecimal.price(price, field: "price"),
            btcQuantity: try StoredDecimal.amount(btcQuantity, field: "btcQuantity"),
            usdNotional: try StoredDecimal.money(usdNotional, field: "usdNotional"),
            fee: try StoredDecimal.money(fee, field: "fee"),
            executedAt: executedAt,
            priceSourceTradeId: priceSourceTradeId,
            usdBalanceAfter: try StoredDecimal.money(usdBalanceAfter, field: "usdBalanceAfter"),
            btcBalanceAfter: try StoredDecimal.amount(btcBalanceAfter, field: "btcBalanceAfter")
        )
    }
}

extension SymbolRulesRecord {
    convenience init(_ rules: SymbolRules, updatedAt: Date) {
        self.init(
            symbol: rules.symbol,
            tickSize: StoredDecimal.text(rules.tickSize),
            minQuantity: StoredDecimal.text(rules.minQuantity.value),
            maxQuantity: StoredDecimal.text(rules.maxQuantity.value),
            stepSize: StoredDecimal.text(rules.stepSize),
            minNotional: StoredDecimal.text(rules.minNotional.amount),
            maxNotional: rules.maxNotional.map { StoredDecimal.text($0.amount) },
            updatedAt: updatedAt
        )
    }

    func update(from rules: SymbolRules, updatedAt date: Date) {
        tickSize = StoredDecimal.text(rules.tickSize)
        minQuantity = StoredDecimal.text(rules.minQuantity.value)
        maxQuantity = StoredDecimal.text(rules.maxQuantity.value)
        stepSize = StoredDecimal.text(rules.stepSize)
        minNotional = StoredDecimal.text(rules.minNotional.amount)
        maxNotional = rules.maxNotional.map { StoredDecimal.text($0.amount) }
        updatedAt = date
    }

    func rules() throws(PersistenceError) -> SymbolRules {
        SymbolRules(
            symbol: symbol,
            tickSize: try StoredDecimal.decimal(tickSize, field: "tickSize"),
            minQuantity: try StoredDecimal.amount(minQuantity, field: "minQuantity"),
            maxQuantity: try StoredDecimal.amount(maxQuantity, field: "maxQuantity"),
            stepSize: try StoredDecimal.decimal(stepSize, field: "stepSize"),
            minNotional: try StoredDecimal.money(minNotional, field: "minNotional"),
            maxNotional: try maxNotional.map { text throws(PersistenceError) in
                try StoredDecimal.money(text, field: "maxNotional")
            }
        )
    }
}

/// One cached candle in a `CandleCacheRecord` payload.
struct CachedCandleDTO: Codable, Hashable, Sendable {
    let openTime: Int64
    let closeTime: Int64
    let open: String
    let high: String
    let low: String
    let close: String
    let volume: String
    let isClosed: Bool

    init(_ candle: Candle) {
        openTime = candle.openTime.millisecondsSince1970
        closeTime = candle.closeTime.millisecondsSince1970
        open = StoredDecimal.text(candle.open.value)
        high = StoredDecimal.text(candle.high.value)
        low = StoredDecimal.text(candle.low.value)
        close = StoredDecimal.text(candle.close.value)
        volume = StoredDecimal.text(candle.volume.value)
        isClosed = candle.isClosed
    }

    func candle(interval: CandleInterval) throws(PersistenceError) -> Candle {
        Candle(
            interval: interval,
            openTime: Date(millisecondsSince1970: openTime),
            closeTime: Date(millisecondsSince1970: closeTime),
            open: try StoredDecimal.price(open, field: "open"),
            high: try StoredDecimal.price(high, field: "high"),
            low: try StoredDecimal.price(low, field: "low"),
            close: try StoredDecimal.price(close, field: "close"),
            volume: try StoredDecimal.amount(volume, field: "volume"),
            isClosed: isClosed
        )
    }
}
