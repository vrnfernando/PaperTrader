import Foundation

/// Binance spot REST market-data endpoints. Symbols are uppercase here; the UI never shows them.
enum BinanceEndpoints {
    static let symbol = "BTCUSDT"
    static let maxKlineLimit = 1_000

    /// Hosts in priority order. `data-api.binance.vision` serves market data where
    /// `api.binance.com` is region-restricted (HTTP 451).
    static let restHosts: [URL] = [
        "https://api.binance.com",
        "https://data-api.binance.vision",
        "https://api1.binance.com",
        "https://api2.binance.com",
        "https://api3.binance.com",
        "https://api4.binance.com"
    ].compactMap(URL.init(string:))

    static func klines(
        symbol: String = symbol,
        interval: CandleInterval,
        limit: Int,
        startTime: Date? = nil
    ) -> Endpoint {
        var items = [
            URLQueryItem(name: "symbol", value: symbol),
            URLQueryItem(name: "interval", value: interval.rawValue),
            URLQueryItem(name: "limit", value: String(min(max(limit, 1), maxKlineLimit)))
        ]
        if let startTime {
            items.append(URLQueryItem(name: "startTime", value: String(startTime.millisecondsSince1970)))
        }
        return Endpoint(path: "/api/v3/klines", queryItems: items, weight: 2)
    }

    static func ticker24h(symbol: String = symbol) -> Endpoint {
        Endpoint(path: "/api/v3/ticker/24hr", queryItems: [URLQueryItem(name: "symbol", value: symbol)], weight: 2)
    }

    static func tickerPrice(symbol: String = symbol) -> Endpoint {
        Endpoint(path: "/api/v3/ticker/price", queryItems: [URLQueryItem(name: "symbol", value: symbol)], weight: 2)
    }

    static func exchangeInfo(symbol: String = symbol) -> Endpoint {
        Endpoint(path: "/api/v3/exchangeInfo", queryItems: [URLQueryItem(name: "symbol", value: symbol)], weight: 20)
    }
}
