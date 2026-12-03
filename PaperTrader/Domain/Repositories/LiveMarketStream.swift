import Foundation

/// The live market feed.
///
/// Every call to a stream-returning method creates a new subscriber stream, so several consumers
/// can observe the feed independently.
protocol LiveMarketStream: Sendable {
    func connectionStates() -> AsyncStream<StreamConnectionState>
    /// De-duplicated `@trade` ticks in increasing trade-id order.
    func priceTicks() -> AsyncStream<PriceTick>
    /// Live updates to the candle currently forming for `interval`, and each candle as it closes.
    func candleUpdates(interval: CandleInterval) -> AsyncStream<Candle>
    /// Rolling 24-hour statistics, about once a second.
    func statsUpdates() -> AsyncStream<MarketStats>
    func start() async
    func stop() async
}
