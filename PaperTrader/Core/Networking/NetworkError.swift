import Foundation

/// Transport-level failures from `HTTPClient`. Cancellation is reported as `CancellationError`.
enum NetworkError: Error, Hashable, Sendable {
    /// The device has no usable connection.
    case offline
    case timeout
    /// No host could be reached.
    case unreachable
    /// HTTP 429 that persisted through every attempt.
    case rateLimited(retryAfter: Duration?)
    /// HTTP 418: requests are blocked until `until`.
    case banned(until: Date)
    /// HTTP 451 from every host.
    case regionRestricted
    /// Any other unsuccessful status after retries.
    case http(statusCode: Int)
    /// The response body did not match the expected shape.
    case decoding
    case invalidRequest
}
