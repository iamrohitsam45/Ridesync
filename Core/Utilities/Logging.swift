import Foundation
import OSLog
import RideSyncKit

/// Structured OSLog categories. Sensitive values must use `privacy: .private` (the default for interpolated strings).
enum Log {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.ridesync.app"
    static let app = Logger(subsystem: subsystem, category: "app")
    static let auth = Logger(subsystem: subsystem, category: "auth")
    static let ride = Logger(subsystem: subsystem, category: "ride")
    static let location = Logger(subsystem: subsystem, category: "location")
    static let payment = Logger(subsystem: subsystem, category: "payment")
    static let network = Logger(subsystem: subsystem, category: "network")
    static let simulation = Logger(subsystem: subsystem, category: "simulation")
    static let performance = Logger(subsystem: subsystem, category: "performance")
}

/// Signposted performance measurements (visible in Instruments).
enum PerformanceTrace {
    private static let signposter = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "com.ridesync.app", category: "performance")

    static func measure<T>(_ name: StaticString, _ work: () async throws -> T) async rethrows -> T {
        let id = signposter.makeSignpostID()
        let state = signposter.beginInterval(name, id: id)
        let start = Date()
        defer {
            signposter.endInterval(name, state)
            let label = String(describing: name)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            Log.performance.debug("\(label, privacy: .public) took \(ms, privacy: .public) ms")
        }
        return try await work()
    }
}

enum Formatters {
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    static let dateTime: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static func distance(_ meters: Double) -> String {
        meters < 1000 ? "\(Int(meters.rounded())) m" : String(format: "%.1f km", meters / 1000)
    }

    static func duration(_ seconds: Int) -> String {
        let minutes = max(1, Int((Double(seconds) / 60).rounded()))
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    static func eta(_ seconds: Int) -> String {
        Formatters.time.string(from: Date().addingTimeInterval(TimeInterval(seconds)))
    }
}
