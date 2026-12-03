import Foundation

/// Injectable time source.
///
/// This shadows the standard library's `Clock` protocol inside the module; refer to that one
/// as `Swift.Clock` (ADR-007).
protocol Clock: Sendable {
    /// Wall-clock time, for timestamps shown to the user or stored in the ledger.
    var now: Date { get }
    /// Monotonic time since an arbitrary fixed origin shared by every instance. Unaffected by
    /// wall-clock changes; use it only to measure ages and durations.
    var uptime: Duration { get }
}
