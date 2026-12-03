import Foundation

/// An ordered, de-duplicated, size-capped list of candles for one interval.
///
/// Candles are keyed by `openTime`: an incoming candle replaces the one with the same open time,
/// otherwise it is inserted in order. When the series grows past `capacity`, the oldest candles
/// are dropped.
struct CandleSeries: Hashable, Sendable {
    static let defaultCapacity = 1_000

    let capacity: Int
    private(set) var candles: [Candle]

    init(_ candles: [Candle] = [], capacity: Int = Self.defaultCapacity) {
        self.capacity = max(1, capacity)
        self.candles = []
        merge(candles)
    }

    var lastOpenTime: Date? { candles.last?.openTime }

    /// Merges a batch (REST history or a backfill).
    mutating func merge(_ incoming: [Candle]) {
        guard !incoming.isEmpty else { return }
        var byOpenTime = Dictionary(candles.map { ($0.openTime, $0) }, uniquingKeysWith: { _, new in new })
        for candle in incoming {
            byOpenTime[candle.openTime] = candle
        }
        candles = byOpenTime.values.sorted { $0.openTime < $1.openTime }
        trim()
    }

    /// Applies one live update. The common cases, updating or appending the newest candle, are O(1).
    mutating func apply(_ candle: Candle) {
        guard let last = candles.last else {
            candles = [candle]
            return
        }
        if candle.openTime == last.openTime {
            candles[candles.count - 1] = candle
        } else if candle.openTime > last.openTime {
            candles.append(candle)
            trim()
        } else {
            merge([candle])
        }
    }

    private mutating func trim() {
        if candles.count > capacity {
            candles.removeFirst(candles.count - capacity)
        }
    }
}
