import Foundation
@testable import PaperTrader

/// A clock that only moves when told to.
final class FixedClock: Clock {
    private struct Reading {
        var now: Date
        var uptime: Duration
    }

    private let reading: Locked<Reading>

    init(now: Date = TestData.referenceDate, uptime: Duration = .seconds(1_000)) {
        reading = Locked(Reading(now: now, uptime: uptime))
    }

    var now: Date { reading.current.now }
    var uptime: Duration { reading.current.uptime }

    func advance(seconds: Int) {
        advance(by: .seconds(seconds))
    }

    func advance(by duration: Duration) {
        reading.withLock {
            $0.now = $0.now.addingTimeInterval(duration.timeInterval)
            $0.uptime += duration
        }
    }

    func set(now: Date) {
        reading.withLock { $0.now = now }
    }
}
