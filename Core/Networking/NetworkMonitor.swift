import Foundation
import Network
import Observation

/// Publishes reachability for the offline banner and listener lifecycle decisions.
@MainActor
@Observable
final class NetworkMonitor {
    private(set) var isConnected = true
    private(set) var isExpensive = false
    /// Demo developer panel can force "offline" to exercise error paths.
    var simulatedOffline = false

    var isOnline: Bool { isConnected && !simulatedOffline }

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.ridesync.network-monitor")

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            let expensive = path.isExpensive
            Task { @MainActor [weak self] in
                self?.isConnected = connected
                self?.isExpensive = expensive
            }
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }
}
