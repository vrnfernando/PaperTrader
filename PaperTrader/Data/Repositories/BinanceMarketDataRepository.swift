import Foundation
import OSLog

/// `MarketDataRepository` over the REST source, caching candles and rules in SwiftData.
///
/// Cache failures are logged and never fail a request that the network answered.
struct BinanceMarketDataRepository: MarketDataRepository {
    private let remote: any MarketDataRemoteSource
    private let cache: MarketCacheStore
    private let clock: any Clock
    private let symbol: String
    private let bundledRules: @Sendable () -> SymbolRules?

    init(
        remote: any MarketDataRemoteSource,
        cache: MarketCacheStore,
        clock: any Clock,
        symbol: String = BinanceEndpoints.symbol,
        bundledRules: @escaping @Sendable () -> SymbolRules? = { BundledSymbolRules.load() }
    ) {
        self.remote = remote
        self.cache = cache
        self.clock = clock
        self.symbol = symbol
        self.bundledRules = bundledRules
    }

    func historicalCandles(interval: CandleInterval, limit: Int) async throws -> [Candle] {
        let candles = try await remote.candles(interval: interval, limit: limit, startTime: nil)
        do {
            try await cache.saveCandles(candles, interval: interval, at: clock.now)
        } catch {
            Log.persistence.error("Caching \(interval.rawValue, privacy: .public) candles failed: \(error, privacy: .public)")
        }
        return candles
    }

    func candles(interval: CandleInterval, since start: Date, limit: Int) async throws -> [Candle] {
        let candles = try await remote.candles(interval: interval, limit: limit, startTime: start)
        do {
            var merged = CandleSeries(await cachedCandles(interval: interval)?.candles ?? [])
            merged.merge(candles)
            try await cache.saveCandles(merged.candles, interval: interval, at: clock.now)
        } catch {
            Log.persistence.error("Caching \(interval.rawValue, privacy: .public) backfill failed: \(error, privacy: .public)")
        }
        return candles
    }

    func cachedCandles(interval: CandleInterval) async -> CachedCandles? {
        do {
            return try await cache.cachedCandles(interval: interval)
        } catch {
            Log.persistence.error("Reading cached candles failed: \(error, privacy: .public)")
            return nil
        }
    }

    func stats24h() async throws -> MarketStats {
        try await remote.stats24h()
    }

    func latestPrice() async throws -> Price {
        try await remote.latestPrice()
    }

    /// Fresh rules when the exchange answers; otherwise the cached copy, then the bundled one.
    func symbolRules() async throws -> SymbolRules {
        do {
            let rules = try await remote.symbolRules()
            do {
                try await cache.saveRules(rules, at: clock.now)
            } catch {
                Log.persistence.error("Caching exchange rules failed: \(error, privacy: .public)")
            }
            return rules
        } catch let error as MarketDataError {
            if let cached = try? await cache.cachedRules(symbol: symbol) { return cached }
            if let bundled = bundledRules(), bundled.symbol == symbol {
                Log.persistence.notice("Using bundled exchange rules")
                return bundled
            }
            throw error
        }
    }
}

/// Exchange rules shipped in the app bundle, for a first launch without network.
enum BundledSymbolRules {
    static let resourceName = "exchangeInfo_BTCUSDT"

    static func load(bundle: Bundle = .main, symbol: String = BinanceEndpoints.symbol) -> SymbolRules? {
        guard let url = bundle.url(forResource: resourceName, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let dto = try? JSONDecoder().decode(ExchangeInfoDTO.self, from: data) else {
            return nil
        }
        return try? BinanceMapper.rules(dto, symbol: symbol)
    }
}
