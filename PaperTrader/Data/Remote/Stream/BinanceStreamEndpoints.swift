import Foundation

/// Binance spot market streams. Stream names are lowercase.
enum BinanceStreamEndpoints {
    static let streamSymbol = BinanceEndpoints.symbol.lowercased()

    /// Hosts in priority order. `data-stream.binance.vision` serves market data only and is the
    /// fallback where `stream.binance.com` is unreachable.
    static let hosts: [URL] = [
        "wss://stream.binance.com:9443",
        "wss://stream.binance.com:443",
        "wss://data-stream.binance.vision"
    ].compactMap(URL.init(string:))

    static let tradeStream = "\(streamSymbol)@trade"
    static let miniTickerStream = "\(streamSymbol)@miniTicker"

    static func klineStream(_ interval: CandleInterval) -> String {
        "\(streamSymbol)@kline_\(interval.rawValue)"
    }

    /// Trade and mini-ticker streams plus one kline stream per interval, in `allCases` order.
    static func streamNames(intervals: Set<CandleInterval>) -> [String] {
        [tradeStream, miniTickerStream] + CandleInterval.allCases.filter(intervals.contains).map(klineStream)
    }

    /// A combined-stream URL: `<host>/stream?streams=a/b/c`.
    static func combinedURL(host: URL, intervals: Set<CandleInterval>) -> URL? {
        var components = URLComponents(url: host, resolvingAgainstBaseURL: false)
        components?.path = "/stream"
        components?.percentEncodedQuery = "streams=" + streamNames(intervals: intervals).joined(separator: "/")
        return components?.url
    }
}

/// A live `SUBSCRIBE` / `UNSUBSCRIBE` request on an open connection.
struct StreamSubscriptionRequest: Encodable, Hashable, Sendable {
    enum Method: String, Encodable, Sendable {
        case subscribe = "SUBSCRIBE"
        case unsubscribe = "UNSUBSCRIBE"
    }

    let method: Method
    let params: [String]
    let id: Int

    func jsonText() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let text = String(bytes: try encoder.encode(self), encoding: .utf8) else {
            throw EncodingError.invalidValue(self, .init(codingPath: [], debugDescription: "Not UTF-8"))
        }
        return text
    }
}
