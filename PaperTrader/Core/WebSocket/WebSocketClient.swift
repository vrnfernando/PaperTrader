import Foundation

enum WebSocketMessage: Hashable, Sendable {
    case text(String)
    case data(Data)
}

/// One socket connection. `messages` finishes when the socket closes, normally or with an error.
protocol WebSocketConnection: Sendable {
    var messages: AsyncThrowingStream<WebSocketMessage, any Error> { get }
    func send(_ message: WebSocketMessage) async throws
    /// Sends a ping frame and waits for the pong.
    func sendPing() async throws
    /// Closes the socket and finishes `messages`. Safe to call more than once.
    func close()
}

/// Opens connections. Each call starts a new, independent socket.
protocol WebSocketClient: Sendable {
    func connect(to url: URL) -> any WebSocketConnection
}
