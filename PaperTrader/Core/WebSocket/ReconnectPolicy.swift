import Foundation

/// Timing rules for a long-lived market stream.
struct ReconnectPolicy: Hashable, Sendable {
    static let standard = ReconnectPolicy(
        backoff: ExponentialBackoff(base: .milliseconds(500), cap: .seconds(30)),
        stableConnection: .seconds(60),
        silenceTimeout: .seconds(10),
        pingInterval: .seconds(15),
        maxConnectionAge: .seconds(23 * 3_600 + 50 * 60),
        minimumSendSpacing: .milliseconds(250),
        attemptBudget: 250,
        attemptWindow: .seconds(5 * 60)
    )

    /// Delay before reconnect attempt `n`: full jitter, 0.5 s, 1 s, 2 s … capped at 30 s.
    let backoff: ExponentialBackoff
    /// A connection that lasted this long resets the attempt counter.
    let stableConnection: Duration
    /// No message for this long means the socket is dead.
    let silenceTimeout: Duration
    /// How often the client pings while connected.
    let pingInterval: Duration
    /// Rotate before the server's 24-hour limit.
    let maxConnectionAge: Duration
    /// Space between outgoing frames. 250 ms keeps under the 5-messages-per-second limit.
    let minimumSendSpacing: Duration
    /// Connection attempts allowed per `attemptWindow`, below the 300-per-5-minutes IP limit.
    let attemptBudget: Int
    let attemptWindow: Duration
}

/// Sliding-window count of connection attempts.
struct ConnectionAttemptBudget: Hashable, Sendable {
    let limit: Int
    let window: Duration
    private var attempts: [Duration] = []

    init(limit: Int, window: Duration) {
        self.limit = max(1, limit)
        self.window = window
    }

    mutating func record(at uptime: Duration) {
        prune(at: uptime)
        attempts.append(uptime)
    }

    /// How long to wait before another attempt is allowed.
    mutating func delay(at uptime: Duration) -> Duration {
        prune(at: uptime)
        guard attempts.count >= limit, let oldest = attempts.first else { return .zero }
        return max(.zero, oldest + window - uptime)
    }

    private mutating func prune(at uptime: Duration) {
        attempts.removeAll { uptime - $0 >= window }
    }
}

/// Reserves send slots at least `spacing` apart, even when callers overlap.
struct OutboundThrottle: Hashable, Sendable {
    let spacing: Duration
    private var nextSlot: Duration?

    init(spacing: Duration) {
        self.spacing = spacing
    }

    /// Reserves the next slot and returns how long to wait for it.
    mutating func reserve(at uptime: Duration) -> Duration {
        let slot = max(uptime, nextSlot ?? uptime)
        nextSlot = slot + spacing
        return slot - uptime
    }
}
