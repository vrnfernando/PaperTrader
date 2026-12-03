import Foundation
import XCTest
@testable import PaperTrader

/// A socket driven by the test: frames are pushed with `deliver`, the server side closes with `fail`.
final class MockWebSocketConnection: WebSocketConnection {
    private struct State {
        var sent: [String] = []
        var pings = 0
        var closed = false
    }

    let url: URL
    let messages: AsyncThrowingStream<WebSocketMessage, any Error>
    private let continuation: AsyncThrowingStream<WebSocketMessage, any Error>.Continuation
    private let state = Locked(State())

    init(url: URL) {
        self.url = url
        (messages, continuation) = AsyncThrowingStream.makeStream()
    }

    var sent: [String] { state.current.sent }
    var pingCount: Int { state.current.pings }
    var isClosed: Bool { state.current.closed }

    func deliver(_ text: String) {
        continuation.yield(.text(text))
    }

    func deliverFixture(_ name: String) throws {
        continuation.yield(.data(try Fixture.data(name)))
    }

    /// The server drops the connection.
    func fail() {
        continuation.finish(throwing: MockError(name: "socket dropped"))
    }

    func send(_ message: WebSocketMessage) async throws {
        guard case .text(let text) = message else { return }
        state.withLock { $0.sent.append(text) }
    }

    func sendPing() async throws {
        state.withLock { $0.pings += 1 }
    }

    func close() {
        state.withLock { $0.closed = true }
        continuation.finish()
    }
}

/// Hands out `MockWebSocketConnection`s. Scripted failures make the next connections drop at once.
final class MockWebSocketClient: WebSocketClient {
    private struct State {
        var connections: [MockWebSocketConnection] = []
        var failuresLeft = 0
    }

    private let state = Locked(State())

    var connections: [MockWebSocketConnection] { state.current.connections }

    /// The next `count` connections fail before delivering anything.
    func failNext(_ count: Int) {
        state.withLock { $0.failuresLeft = count }
    }

    func connect(to url: URL) -> any WebSocketConnection {
        let connection = MockWebSocketConnection(url: url)
        let fails = state.withLock { state in
            state.connections.append(connection)
            defer { state.failuresLeft = max(0, state.failuresLeft - 1) }
            return state.failuresLeft > 0
        }
        if fails { connection.fail() }
        return connection
    }

    /// Waits until connection `index` (0-based) has been opened.
    func connection(_ index: Int, file: StaticString = #filePath, line: UInt = #line) async throws -> MockWebSocketConnection {
        try await waitUntil("connection \(index) opened", file: file, line: line) { self.connections.count > index }
        return connections[index]
    }
}

/// Network status driven by the test. New subscribers get the current status first.
final class MockConnectivityMonitor: ConnectivityMonitoring {
    private let broadcaster = Broadcaster<NetworkStatus>(
        bufferSize: 8,
        initial: .available(isExpensive: false, isConstrained: false)
    )

    func statusUpdates() -> AsyncStream<NetworkStatus> {
        broadcaster.subscribe()
    }

    func send(_ status: NetworkStatus) {
        broadcaster.yield(status)
    }
}

/// Polls `condition` until it holds, failing the test after `timeout`.
func waitUntil(
    _ description: String,
    timeout: Duration = .seconds(5),
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: @Sendable () async -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    XCTFail("Timed out waiting for \(description)", file: file, line: line)
    throw MockError(name: "timeout")
}
