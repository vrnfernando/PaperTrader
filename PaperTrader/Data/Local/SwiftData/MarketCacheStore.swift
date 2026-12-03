import Foundation
import SwiftData

/// Cached candles and exchange rules, for the offline chart and order validation.
@ModelActor
actor MarketCacheStore {
    /// Stores the newest `capacity` candles for the interval, replacing what was cached.
    func saveCandles(
        _ candles: [Candle],
        interval: CandleInterval,
        at date: Date,
        capacity: Int = CandleSeries.defaultCapacity
    ) throws {
        let kept = CandleSeries(candles, capacity: capacity).candles
        let payload = try JSONEncoder().encode(kept.map(CachedCandleDTO.init))
        let key = interval.rawValue
        let existing = try modelContext.fetch(FetchDescriptor<CandleCacheRecord>(predicate: #Predicate { $0.interval == key }))
        if let record = existing.first {
            record.payload = payload
            record.count = kept.count
            record.updatedAt = date
        } else {
            modelContext.insert(CandleCacheRecord(interval: key, payload: payload, count: kept.count, updatedAt: date))
        }
        try save()
    }

    func cachedCandles(interval: CandleInterval) throws -> CachedCandles? {
        let key = interval.rawValue
        let records = try modelContext.fetch(FetchDescriptor<CandleCacheRecord>(predicate: #Predicate { $0.interval == key }))
        guard let record = records.first else { return nil }
        let dtos = try JSONDecoder().decode([CachedCandleDTO].self, from: record.payload)
        let candles = try dtos.map { dto throws(PersistenceError) in try dto.candle(interval: interval) }
        return CachedCandles(candles: candles, updatedAt: record.updatedAt)
    }

    func saveRules(_ rules: SymbolRules, at date: Date) throws {
        let symbol = rules.symbol
        let existing = try modelContext.fetch(FetchDescriptor<SymbolRulesRecord>(predicate: #Predicate { $0.symbol == symbol }))
        if let record = existing.first {
            record.update(from: rules, updatedAt: date)
        } else {
            modelContext.insert(SymbolRulesRecord(rules, updatedAt: date))
        }
        try save()
    }

    func cachedRules(symbol: String) throws -> SymbolRules? {
        let records = try modelContext.fetch(FetchDescriptor<SymbolRulesRecord>(predicate: #Predicate { $0.symbol == symbol }))
        return try records.first?.rules()
    }

    private func save() throws {
        modelContext.autosaveEnabled = false
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }
}
