import Foundation

/// The real clock. `uptime` uses `ContinuousClock`, which keeps counting while the device sleeps,
/// so a quote captured before a suspension never looks fresh afterwards.
struct SystemClock: Clock {
    /// One origin for the whole process, so `uptime` values from different instances compare.
    private static let origin = ContinuousClock.now

    var now: Date { Date() }
    var uptime: Duration { Self.origin.duration(to: .now) }
}
