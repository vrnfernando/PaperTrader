import Foundation
import Network

enum NetworkStatus: Hashable, Sendable {
    /// `isConstrained` is Low Data Mode; `isExpensive` is cellular or a personal hotspot.
    case available(isExpensive: Bool, isConstrained: Bool)
    case unavailable

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

protocol ConnectivityMonitoring: Sendable {
    /// The current status first, then every change. Each call starts its own monitor.
    func statusUpdates() -> AsyncStream<NetworkStatus>
}

/// `NWPathMonitor` as an `AsyncStream`.
struct NWPathConnectivityMonitor: ConnectivityMonitoring {
    func statusUpdates() -> AsyncStream<NetworkStatus> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                guard path.status == .satisfied else {
                    continuation.yield(.unavailable)
                    return
                }
                continuation.yield(.available(isExpensive: path.isExpensive, isConstrained: path.isConstrained))
            }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "com.nextventures.PaperTrader.connectivity"))
        }
    }
}
