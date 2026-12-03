import Foundation

/// Market-data failures, independent of transport. The Data layer maps HTTP and socket errors
/// to these cases.
enum MarketDataError: Error, Hashable, Sendable {
    /// HTTP 429. Retry after the given delay, when the server sent one.
    case rateLimited(retryAfter: Duration?)
    /// HTTP 418. No REST calls until `until`.
    case ipBanned(until: Date)
    /// HTTP 451 on every known host.
    case regionRestricted
    case offline
    case timeout
    /// No host answered.
    case unreachable
    /// An unsuccessful HTTP status after all retries.
    case server(statusCode: Int)
    /// The payload could not be decoded or held invalid values.
    case invalidResponse

    /// A short message for a banner or an error state.
    var userMessage: String {
        switch self {
        case .rateLimited:
            return String(localized: "Too many requests. Market data will refresh shortly.")
        case .ipBanned(let until):
            let time = until.formatted(date: .omitted, time: .shortened)
            return String(localized: "Binance has paused requests from this network until \(time).")
        case .regionRestricted:
            return String(localized: "Binance market data isn't available in your region.")
        case .offline:
            return String(localized: "You're offline. Showing the last saved data.")
        case .timeout:
            return String(localized: "The connection timed out. Trying again soon.")
        case .unreachable:
            return String(localized: "Can't reach Binance right now.")
        case .server(let statusCode):
            return String(localized: "Binance returned an error (\(statusCode)). Trying again soon.")
        case .invalidResponse:
            return String(localized: "Market data is unavailable right now.")
        }
    }

    /// Whether this stops every request until the user does something or time passes, rather than
    /// being a transient blip worth a non-blocking banner.
    var isBlocking: Bool {
        switch self {
        case .ipBanned, .regionRestricted: true
        default: false
        }
    }
}
