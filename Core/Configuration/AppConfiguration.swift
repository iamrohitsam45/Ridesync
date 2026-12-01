import Foundation
import RideSyncKit

/// The three runtime environments. Selected by build configuration (Info.plist `RSEnvironment`)
/// and overridable with the launch argument `-RSEnvironment demo|emulator|production`.
enum AppEnvironmentKind: String, CaseIterable, Sendable {
    case demo
    case emulator
    case production

    var displayName: String {
        switch self {
        case .demo: return "Demo"
        case .emulator: return "Firebase Emulator"
        case .production: return "Production"
        }
    }
}

/// Supported city configuration. Bengaluru is the default demo city; add more cities here.
struct CityConfiguration: Sendable, Equatable {
    let name: String
    let center: GeoPoint
    let spanDegrees: Double
    let currencyCode: String
    let timeZoneIdentifier: String
    let popularPlaces: [Place]

    func contains(_ point: GeoPoint) -> Bool {
        abs(point.latitude - center.latitude) <= spanDegrees && abs(point.longitude - center.longitude) <= spanDegrees
    }

    static let bengaluru = CityConfiguration(
        name: "Bengaluru",
        center: GeoPoint(latitude: 12.9716, longitude: 77.5946),
        spanDegrees: 0.25,
        currencyCode: "INR",
        timeZoneIdentifier: "Asia/Kolkata",
        popularPlaces: [
            Place(id: "blr-mg-road", name: "MG Road Metro", address: "Mahatma Gandhi Rd, Bengaluru", coordinate: GeoPoint(latitude: 12.9756, longitude: 77.6050)),
            Place(id: "blr-koramangala", name: "Koramangala 5th Block", address: "Koramangala, Bengaluru", coordinate: GeoPoint(latitude: 12.9352, longitude: 77.6245)),
            Place(id: "blr-indiranagar", name: "Indiranagar 100 Ft Rd", address: "Indiranagar, Bengaluru", coordinate: GeoPoint(latitude: 12.9719, longitude: 77.6412)),
            Place(id: "blr-whitefield", name: "ITPL Whitefield", address: "Whitefield, Bengaluru", coordinate: GeoPoint(latitude: 12.9868, longitude: 77.7366)),
            Place(id: "blr-electronic-city", name: "Electronic City Phase 1", address: "Electronic City, Bengaluru", coordinate: GeoPoint(latitude: 12.8452, longitude: 77.6602)),
            Place(id: "blr-airport", name: "Kempegowda Intl Airport", address: "KIAL Rd, Devanahalli", coordinate: GeoPoint(latitude: 13.1989, longitude: 77.7063)),
            Place(id: "blr-cubbon", name: "Cubbon Park", address: "Kasturba Rd, Bengaluru", coordinate: GeoPoint(latitude: 12.9763, longitude: 77.5929)),
            Place(id: "blr-jayanagar", name: "Jayanagar 4th Block", address: "Jayanagar, Bengaluru", coordinate: GeoPoint(latitude: 12.9250, longitude: 77.5838)),
            Place(id: "blr-hsr", name: "HSR Layout Sector 1", address: "HSR Layout, Bengaluru", coordinate: GeoPoint(latitude: 12.9116, longitude: 77.6474)),
            Place(id: "blr-majestic", name: "Majestic Bus Stand", address: "Kempegowda Bus Station, Bengaluru", coordinate: GeoPoint(latitude: 12.9774, longitude: 77.5713))
        ]
    )
}

/// Resolved, immutable app configuration.
struct AppConfiguration: Sendable {
    let environment: AppEnvironmentKind
    let city: CityConfiguration
    /// True when GoogleService-Info.plist is bundled.
    let firebaseConfigPresent: Bool
    /// Set when a Firebase environment was requested but could not be used, so the UI can say why Demo is running.
    let fallbackReason: String?
    let isUITesting: Bool
    let emulatorHost: String

    static func resolve(bundle: Bundle = .main, processInfo: ProcessInfo = .processInfo) -> AppConfiguration {
        let args = processInfo.arguments
        var requested = AppEnvironmentKind(rawValue: bundle.object(forInfoDictionaryKey: "RSEnvironment") as? String ?? "") ?? .demo
        if let index = args.firstIndex(of: "-RSEnvironment"), index + 1 < args.count,
           let override = AppEnvironmentKind(rawValue: args[index + 1]) {
            requested = override
        }
        let hasPlist = bundle.path(forResource: "GoogleService-Info", ofType: "plist") != nil
        var fallback: String?
        var resolved = requested
        #if canImport(FirebaseCore)
        if requested != .demo && !hasPlist {
            resolved = .demo
            fallback = "GoogleService-Info.plist is missing, so RideSync started in Demo mode. Add your Firebase config to use \(requested.displayName)."
        }
        #else
        if requested != .demo {
            resolved = .demo
            fallback = "Firebase SDK is not linked in this build, so RideSync started in Demo mode."
        }
        #endif
        return AppConfiguration(
            environment: resolved,
            city: .bengaluru,
            firebaseConfigPresent: hasPlist,
            fallbackReason: fallback,
            isUITesting: args.contains("-RSUITesting"),
            emulatorHost: processInfo.environment["RS_EMULATOR_HOST"] ?? "127.0.0.1"
        )
    }
}
