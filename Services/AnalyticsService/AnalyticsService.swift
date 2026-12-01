import Foundation
import RideSyncKit
#if canImport(FirebaseAnalytics)
import FirebaseAnalytics
#endif

/// Non-sensitive product analytics. Never include precise location, messages or personal identifiers.
enum AnalyticsEvent: String, Sendable {
    case loginCompleted = "login_completed"
    case destinationSelected = "destination_selected"
    case fareEstimated = "fare_estimated"
    case rideRequested = "ride_requested"
    case driverAssigned = "driver_assigned"
    case rideStarted = "ride_started"
    case rideCompleted = "ride_completed"
    case paymentCompleted = "payment_completed"
    case rideCancelled = "ride_cancelled"
    case ratingSubmitted = "rating_submitted"
}

/// Allowed parameter keys — enforced so nobody accidentally logs PII.
enum AnalyticsParam: String, Sendable {
    case category, paymentMethod = "payment_method", role, method, stars, status, simulated
}

protocol AnalyticsTracking: Sendable {
    func track(_ event: AnalyticsEvent, _ parameters: [AnalyticsParam: String])
}

extension AnalyticsTracking {
    func track(_ event: AnalyticsEvent) { track(event, [:]) }
}

struct AnalyticsService: AnalyticsTracking {
    let sendToFirebase: Bool

    func track(_ event: AnalyticsEvent, _ parameters: [AnalyticsParam: String]) {
        let params = Dictionary(uniqueKeysWithValues: parameters.map { ($0.key.rawValue, $0.value) })
        Log.app.info("analytics \(event.rawValue, privacy: .public) \(params.description, privacy: .public)")
        #if canImport(FirebaseAnalytics)
        if sendToFirebase { Analytics.logEvent(event.rawValue, parameters: params) }
        #endif
    }
}
