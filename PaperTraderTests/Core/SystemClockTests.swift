import XCTest
@testable import PaperTrader

final class SystemClockTests: XCTestCase {
    func testUptimeIsMonotonicAndSharedAcrossInstances() {
        let first = SystemClock().uptime
        let second = SystemClock().uptime

        XCTAssertGreaterThanOrEqual(first, .zero)
        XCTAssertGreaterThanOrEqual(second, first)
    }

    func testNowIsWallClock() {
        XCTAssertLessThan(abs(SystemClock().now.timeIntervalSinceNow), 5)
    }
}
