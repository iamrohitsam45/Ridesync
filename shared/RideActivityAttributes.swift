import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// Shared between the app (starts/updates) and the widget extension (renders).
struct RideActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var status: String
        var statusTitle: String
        var etaMinutes: Int?
        var progress: Double
        /// "pickup" while the driver approaches, "destination" during the trip.
        var leg: String
        var pin: String?
    }

    var rideId: String
    var driverName: String
    var vehicleCategory: String
    var vehicleDescription: String
    var registrationNumber: String
    var destinationName: String
}
#endif

/// Shared app-group storage for widgets (recent destinations).
enum SharedStore {
    static let appGroup = "group.com.ridesync.app"
    static let recentDestinationsKey = "recentDestinations"

    struct RecentDestination: Codable, Hashable, Identifiable {
        var id: String
        var name: String
    }

    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static func recentDestinations() -> [RecentDestination] {
        guard let data = defaults?.data(forKey: recentDestinationsKey),
              let list = try? JSONDecoder().decode([RecentDestination].self, from: data) else { return [] }
        return list
    }

    static func saveRecent(_ destination: RecentDestination) {
        var list = recentDestinations().filter { $0.id != destination.id }
        list.insert(destination, at: 0)
        if let data = try? JSONEncoder().encode(Array(list.prefix(5))) { defaults?.set(data, forKey: recentDestinationsKey) }
    }
}
