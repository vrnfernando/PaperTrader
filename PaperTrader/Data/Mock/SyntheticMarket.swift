import Foundation
import os

/// SplitMix64: a tiny, fast, seedable generator. The same seed always gives the same sequence.
struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// A deterministic synthetic BTC/USD market for the Mock environment (ADR-013).
///
/// Prices move in whole basis points from an anchor price, so every value is an exact `Decimal`
/// rounded to the cent. History is generated backwards from the current price, so the chart's
/// last close always meets the live ticks.
final class SyntheticMarket: Sendable {
    static let defaultSeed: UInt64 = 20_260_101
    static let defaultAnchor = Decimal(60_000)

    private struct State {
        var generator: SeededGenerator
        var price: Price
        var tradeId: Int64 = 1_000_000
        var high: Price
        var low: Price
        var forming: [CandleInterval: Candle] = [:]
    }

    private let anchor: Price
    private let seed: UInt64
    private let state: OSAllocatedUnfairLock<State>

    /// `nil` unless `anchor` is a positive price.
    init?(seed: UInt64 = SyntheticMarket.defaultSeed, anchor: Decimal = SyntheticMarket.defaultAnchor) {
        guard let anchorPrice = Price(anchor),
              let high = Price(Self.cents(anchor * 1_012 / 1_000)),
              let low = Price(Self.cents(anchor * 975 / 1_000)) else { return nil }
        self.seed = seed
        self.anchor = anchorPrice
        state = OSAllocatedUnfairLock(initialState: State(
            generator: SeededGenerator(seed: seed),
            price: anchorPrice,
            high: high,
            low: low
        ))
    }

    var currentPrice: Price {
        state.withLock { $0.price }
    }

    /// Moves the price by −4…+4 basis points and returns the trade.
    func nextTick(receivedAt uptime: Duration, at now: Date) -> PriceTick {
        state.withLock { state in
            let basisPoints = Int.random(in: -4...4, using: &state.generator)
            state.price = Price(Self.cents(state.price.value * (1 + Decimal(basisPoints) / 10_000))) ?? state.price
            state.tradeId += 1
            state.high = max(state.high, state.price)
            state.low = min(state.low, state.price)
            let quantityUnits = Int.random(in: 1...500, using: &state.generator)
            return PriceTick(
                price: state.price,
                quantity: BTCAmount(Decimal(quantityUnits) / 100_000) ?? .zero,
                tradeId: state.tradeId,
                tradeTime: now,
                receivedAt: uptime
            )
        }
    }

    /// Folds a tick into the forming candle for `interval` and returns it.
    func formingCandle(_ interval: CandleInterval, applying tick: PriceTick, at now: Date) -> Candle {
        state.withLock { state in
            let openTime = Self.bucketStart(now, interval: interval)
            let length = Int64(interval.duration.components.seconds) * 1_000
            let closeTime = Date(millisecondsSince1970: openTime.millisecondsSince1970 + length - 1)
            let candle: Candle
            if let current = state.forming[interval], current.openTime == openTime {
                candle = Candle(
                    interval: interval,
                    openTime: openTime,
                    closeTime: closeTime,
                    open: current.open,
                    high: max(current.high, tick.price),
                    low: min(current.low, tick.price),
                    close: tick.price,
                    volume: current.volume + tick.quantity,
                    isClosed: false
                )
            } else {
                candle = Candle(
                    interval: interval,
                    openTime: openTime,
                    closeTime: closeTime,
                    open: tick.price,
                    high: tick.price,
                    low: tick.price,
                    close: tick.price,
                    volume: tick.quantity,
                    isClosed: false
                )
            }
            state.forming[interval] = candle
            return candle
        }
    }

    func stats(at now: Date) -> MarketStats {
        state.withLock { state in
            let open = anchor.value * 985 / 1_000
            return MarketStats(
                lastPrice: state.price,
                priceChangePercent: (state.price.value - open) / open * 100,
                highPrice: state.high,
                lowPrice: state.low,
                volume: BTCAmount(Decimal(35_747)) ?? .zero,
                updatedAt: now
            )
        }
    }

    /// `limit` closed candles ending just before the current bucket, plus the forming one,
    /// generated backwards from the current price with a seed per interval.
    func history(interval: CandleInterval, limit: Int, now: Date) -> [Candle] {
        let count = max(1, limit)
        let intervalIndex = UInt64(CandleInterval.allCases.firstIndex(of: interval) ?? 0)
        var generator = SeededGenerator(seed: seed &+ intervalIndex &* 7_919)
        let seconds = Int64(interval.duration.components.seconds)
        let lastOpen = Self.bucketStart(now, interval: interval).millisecondsSince1970
        var close = currentPrice.value
        var candles: [Candle] = []
        candles.reserveCapacity(count)

        for index in 0..<count {
            let step = Decimal(Int.random(in: -40...40, using: &generator)) / 10_000
            let open = Self.cents(close * (1 - step))
            let wickUp = Decimal(Int.random(in: 0...15, using: &generator)) / 10_000
            let wickDown = Decimal(Int.random(in: 0...15, using: &generator)) / 10_000
            let openTime = lastOpen - Int64(index) * seconds * 1_000
            let volume = Decimal(Int.random(in: 100...5_000, using: &generator)) / 100
            if let candle = Self.candle(
                interval: interval,
                openTime: openTime,
                closeTime: openTime + seconds * 1_000 - 1,
                open: open,
                close: close,
                high: Self.cents(max(open, close) * (1 + wickUp)),
                low: Self.cents(min(open, close) * (1 - wickDown)),
                volume: volume,
                isClosed: index > 0
            ) {
                candles.append(candle)
            }
            close = open
        }
        return candles.reversed()
    }

    static func bucketStart(_ date: Date, interval: CandleInterval) -> Date {
        let seconds = Int64(interval.duration.components.seconds) * 1_000
        let milliseconds = date.millisecondsSince1970
        return Date(millisecondsSince1970: milliseconds - milliseconds % seconds)
    }

    private static func cents(_ value: Decimal) -> Decimal {
        value.rounded(scale: 2, mode: .plain)
    }

    // swiftlint:disable:next function_parameter_count
    private static func candle(
        interval: CandleInterval,
        openTime: Int64,
        closeTime: Int64,
        open: Decimal,
        close: Decimal,
        high: Decimal,
        low: Decimal,
        volume: Decimal,
        isClosed: Bool
    ) -> Candle? {
        guard let open = Price(open), let close = Price(close), let high = Price(high), let low = Price(low),
              let volume = BTCAmount(volume) else { return nil }
        return Candle(
            interval: interval,
            openTime: Date(millisecondsSince1970: openTime),
            closeTime: Date(millisecondsSince1970: closeTime),
            open: open,
            high: high,
            low: low,
            close: close,
            volume: volume,
            isClosed: isClosed
        )
    }
}
