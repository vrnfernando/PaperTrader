import XCTest
@testable import PaperTrader

final class StreamPrimitivesTests: XCTestCase {
    // MARK: - ConnectionAttemptBudget

    func testBudgetAllowsAttemptsUpToTheLimit() {
        var budget = ConnectionAttemptBudget(limit: 3, window: .seconds(300))
        for second in 0..<3 {
            XCTAssertEqual(budget.delay(at: .seconds(second)), .zero)
            budget.record(at: .seconds(second))
        }
        XCTAssertEqual(budget.delay(at: .seconds(10)), .seconds(290), "waits until the oldest attempt leaves the window")
        XCTAssertEqual(budget.delay(at: .seconds(300)), .zero)
    }

    func testStandardPolicyStaysUnderBinanceLimits() {
        let policy = ReconnectPolicy.standard
        XCTAssertLessThan(policy.attemptBudget, 300)
        XCTAssertEqual(policy.attemptWindow, .seconds(300))
        XCTAssertGreaterThanOrEqual(policy.minimumSendSpacing, .milliseconds(200), "5 messages per second")
        XCTAssertLessThan(policy.maxConnectionAge, .seconds(24 * 3_600))
    }

    // MARK: - OutboundThrottle

    func testThrottleSpacesOverlappingReservations() {
        var throttle = OutboundThrottle(spacing: .milliseconds(250))
        XCTAssertEqual(throttle.reserve(at: .seconds(10)), .zero)
        XCTAssertEqual(throttle.reserve(at: .seconds(10)), .milliseconds(250))
        XCTAssertEqual(throttle.reserve(at: .seconds(10)), .milliseconds(500))
        XCTAssertEqual(throttle.reserve(at: .seconds(20)), .zero, "idle time frees the slot")
    }

    // MARK: - Broadcaster

    func testBroadcasterFansOutAndReplaysLatest() async throws {
        let broadcaster = Broadcaster<Int>(bufferSize: 8)
        var early = broadcaster.subscribe().makeAsyncIterator()
        broadcaster.yield(1)
        broadcaster.yield(2)
        var late = broadcaster.subscribe().makeAsyncIterator()
        broadcaster.yield(3)

        let earlyValues = [try await early.nextValue(), try await early.nextValue(), try await early.nextValue()]
        XCTAssertEqual(earlyValues, [1, 2, 3])
        let lateValues = [try await late.nextValue(), try await late.nextValue()]
        XCTAssertEqual(lateValues, [2, 3])
    }

    func testBroadcasterStartsWithInitialValue() async throws {
        let broadcaster = Broadcaster<String>(bufferSize: 1, initial: "idle")
        var iterator = broadcaster.subscribe().makeAsyncIterator()
        let first = try await iterator.nextValue()
        XCTAssertEqual(first, "idle")
    }

    func testKeyedBroadcasterTracksActiveKeysAndCallsOnTermination() async throws {
        let broadcaster = KeyedBroadcaster<String, Int>(bufferSize: 4)
        let terminated = expectation(description: "terminated")
        let stream = broadcaster.subscribe("a") { terminated.fulfill() }
        let other = broadcaster.subscribe("b")
        XCTAssertEqual(broadcaster.activeKeys, ["a", "b"])

        let consumer = Task { for await _ in stream {} }
        consumer.cancel()
        await fulfillment(of: [terminated], timeout: 2)

        XCTAssertEqual(broadcaster.activeKeys, ["b"])
        broadcaster.yield(5, to: "b")
        var iterator = other.makeAsyncIterator()
        let value = try await iterator.nextValue()
        XCTAssertEqual(value, 5)
    }

    func testNetworkStatusAvailability() {
        XCTAssertTrue(NetworkStatus.available(isExpensive: true, isConstrained: true).isAvailable)
        XCTAssertFalse(NetworkStatus.unavailable.isAvailable)
    }
}
