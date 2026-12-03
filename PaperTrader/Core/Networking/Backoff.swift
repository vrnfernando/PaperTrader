import Foundation

/// A source of jitter in `0...1`. Injected so delays are deterministic in tests.
protocol JitterSource: Sendable {
    func fraction() -> Double
}

struct SystemJitter: JitterSource {
    func fraction() -> Double { Double.random(in: 0...1) }
}

/// Suspends the caller. Injected so tests can record delays instead of waiting.
protocol Sleeper: Sendable {
    func sleep(for duration: Duration) async throws
}

struct TaskSleeper: Sleeper {
    func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration)
    }
}

/// Exponential backoff with full jitter: attempt `n` waits a random time in
/// `0...min(cap, base × 2ⁿ⁻¹)`.
struct ExponentialBackoff: Hashable, Sendable {
    let base: Duration
    let cap: Duration

    /// The ceiling for attempt `n` (1-based), before jitter.
    func ceiling(forAttempt attempt: Int) -> Duration {
        let exponent = min(max(attempt - 1, 0), 30)
        let raw = base * (1 << exponent)
        return min(raw, cap)
    }

    func delay(forAttempt attempt: Int, jitter: some JitterSource) -> Duration {
        let fraction = min(max(jitter.fraction(), 0), 1)
        return ceiling(forAttempt: attempt) * fraction
    }
}

/// How `HTTPClient` retries 5xx responses, timeouts and 429s.
struct RetryPolicy: Hashable, Sendable {
    static let standard = RetryPolicy(maxAttempts: 3, backoff: ExponentialBackoff(base: .milliseconds(500), cap: .seconds(30)))

    /// Total tries per request, the first one included.
    let maxAttempts: Int
    let backoff: ExponentialBackoff

    /// Parses a `Retry-After` value: delta seconds or an HTTP date.
    static func retryAfter(_ value: String?, now: Date) -> Duration? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        if let seconds = Int(value) {
            return .seconds(max(seconds, 0))
        }
        guard let date = httpDate(value) else { return nil }
        return .seconds(max(Int(date.timeIntervalSince(now).rounded(.up)), 0))
    }

    private static func httpDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value)
    }
}
