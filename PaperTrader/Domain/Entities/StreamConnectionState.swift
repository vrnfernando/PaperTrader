import Foundation

enum StreamConnectionState: Hashable, Sendable {
    case idle
    case connecting
    case connected
    case reconnecting(attempt: Int)
    case offline

    var isConnected: Bool { self == .connected }
}
