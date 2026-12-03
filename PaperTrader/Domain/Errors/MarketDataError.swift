import Foundation

/// Market-data failures, independent of transport. The Data layer maps HTTP and socket errors
/// to these cases.
enum MarketDataError: Error, Hashable, Sendable {
    /// HTTP 429. Retry after the given delay, when the server sent one.
    case rateLimited(retryAfter: Duration?)
    /// HTTP 418. No REST calls until `until`.
    case ipBanned(until: Date?)
    /// HTTP 451 on every known host.
    case regionRestricted
    case offline
    case timeout
    /// HTTP 5xx after all retries.
    case server(statusCode: Int)
    /// The payload could not be decoded.
    case invalidResponse
}
