import Foundation

/// `WebSocketClient` backed by `URLSessionWebSocketTask`. The task answers server pings itself.
struct URLSessionWebSocketClient: WebSocketClient {
    private let session: URLSession

    init(session: URLSession = URLSession(configuration: .default)) {
        self.session = session
    }

    func connect(to url: URL) -> any WebSocketConnection {
        URLSessionWebSocketConnection(task: session.webSocketTask(with: url))
    }
}

private final class URLSessionWebSocketConnection: WebSocketConnection {
    /// Generous, but bounded so a stalled consumer cannot grow memory without limit.
    private static let bufferLimit = 1_024

    private let task: URLSessionWebSocketTask
    let messages: AsyncThrowingStream<WebSocketMessage, any Error>

    init(task: URLSessionWebSocketTask) {
        self.task = task
        messages = AsyncThrowingStream(bufferingPolicy: .bufferingNewest(Self.bufferLimit)) { continuation in
            let receiver = Task {
                do {
                    while !Task.isCancelled {
                        switch try await task.receive() {
                        case .string(let text): continuation.yield(.text(text))
                        case .data(let data): continuation.yield(.data(data))
                        @unknown default: continue
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                receiver.cancel()
                task.cancel(with: .goingAway, reason: nil)
            }
        }
        task.resume()
    }

    func send(_ message: WebSocketMessage) async throws {
        switch message {
        case .text(let text): try await task.send(.string(text))
        case .data(let data): try await task.send(.data(data))
        }
    }

    func sendPing() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            task.sendPing { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
    }
}
