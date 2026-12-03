import Foundation
import OSLog

/// Paces requests against the server's limits, shared by every request of one client.
///
/// - Reads `X-MBX-USED-WEIGHT-1M` and, once usage crosses `slowdownThreshold` of the limit,
///   holds further calls until the next minute window starts.
/// - After a 429, holds calls for the `Retry-After` delay.
/// - After a 418, rejects calls without touching the network until the ban ends.
actor RateLimiter {
    struct Configuration: Hashable, Sendable {
        static let binance = Configuration(weightLimitPerMinute: 6_000, slowdownThreshold: 0.8, defaultBan: .seconds(120))

        let weightLimitPerMinute: Int
        /// Fraction of the limit at which requests start waiting for the next window.
        let slowdownThreshold: Double
        /// Used for a 418 without `Retry-After`.
        let defaultBan: Duration
    }

    private let configuration: Configuration
    private let clock: any Clock
    private let sleeper: any Sleeper
    private var usedWeight = 0
    private var weightWindowEnd: Date?
    private var heldUntil: Date?
    private var bannedUntil: Date?

    init(configuration: Configuration = .binance, clock: any Clock, sleeper: any Sleeper) {
        self.configuration = configuration
        self.clock = clock
        self.sleeper = sleeper
    }

    /// Waits until a request of `weight` may be sent. Throws `NetworkError.banned` during a ban.
    func permit(weight: Int) async throws {
        let now = clock.now
        if let bannedUntil {
            if now < bannedUntil { throw NetworkError.banned(until: bannedUntil) }
            self.bannedUntil = nil
        }
        if let heldUntil {
            self.heldUntil = nil
            try await wait(until: heldUntil, from: now)
        }
        let threshold = Int(Double(configuration.weightLimitPerMinute) * configuration.slowdownThreshold)
        if let windowEnd = weightWindowEnd, usedWeight + weight > threshold {
            Log.networking.notice("Used weight \(self.usedWeight) is near the limit; waiting for the next window")
            usedWeight = 0
            weightWindowEnd = nil
            try await wait(until: windowEnd, from: now)
        }
    }

    func recordUsedWeight(_ weight: Int) {
        let now = clock.now
        let minute = (now.timeIntervalSince1970 / 60).rounded(.down)
        usedWeight = weight
        weightWindowEnd = Date(timeIntervalSince1970: (minute + 1) * 60)
    }

    func recordRateLimited(retryAfter: Duration?) {
        let delay = retryAfter ?? .seconds(1)
        heldUntil = clock.now.addingTimeInterval(delay.timeInterval)
    }

    /// Returns the end of the ban.
    func recordBan(retryAfter: Duration?) -> Date {
        let until = clock.now.addingTimeInterval((retryAfter ?? configuration.defaultBan).timeInterval)
        bannedUntil = until
        return until
    }

    private func wait(until date: Date, from now: Date) async throws {
        let seconds = date.timeIntervalSince(now)
        guard seconds > 0 else { return }
        try await sleeper.sleep(for: .milliseconds(Int64((seconds * 1_000).rounded(.up))))
    }
}

extension Duration {
    /// Seconds as `TimeInterval`, for `Date` arithmetic.
    var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
