import Foundation
import RideSyncKit

/// Authentication/session state driving the root navigation.
enum AuthState: Equatable, Sendable {
    case unknown
    case signedOut
    case needsEmailVerification(email: String)
    case needsProfile(uid: String, email: String?, suggestedName: String?)
    case signedIn(UserProfile)

    var user: UserProfile? {
        if case .signedIn(let user) = self { return user }
        return nil
    }
}

/// A vehicle shown on the map. For unassigned vehicles positions are coarse (server-side) or simulated.
struct VehiclePosition: Identifiable, Equatable, Sendable {
    let id: String
    var coordinate: GeoPoint
    var heading: Double
    var category: RideCategory
}

/// Live location of the assigned driver for an active ride.
struct DriverLocationUpdate: Equatable, Sendable {
    var coordinate: GeoPoint
    var heading: Double
    var etaSeconds: Int?
    var remainingMeters: Double?
    var updatedAt: Date
}

/// A route between two places from MapKit, or explicitly simulated.
struct PlannedRoute: Equatable, Sendable {
    let path: RoutePath
    let distanceMeters: Int
    let durationSeconds: Int
    var isSimulated: Bool { path.isSimulated }
}

/// Everything required to request a ride. The idempotency key is created once per booking attempt
/// and reused on retries so a flaky network can never create two rides.
struct RideRequestDraft: Equatable, Sendable {
    let pickup: Place
    let destination: Place
    let category: RideCategory
    let paymentMethod: PaymentMethod
    let route: PlannedRoute
    let promoCode: String?
    let idempotencyKey: String
}

struct FareQuote: Equatable, Sendable {
    let estimates: [FareBreakdown]
    let promoCode: String?
    let quotedAt: Date
}

/// Incoming ride offer for a driver.
struct RideOffer: Identifiable, Equatable, Sendable {
    var id: String { rideId }
    let rideId: String
    let category: RideCategory
    let pickupName: String
    let pickupCoordinate: GeoPoint
    let destinationName: String
    let distanceToPickupMeters: Int
    let etaSeconds: Int
    let estimatedFare: Money
    let tripDistanceMeters: Int
    let passengerFirstName: String
    let expiresAt: Date
}

enum DriverAvailability: Equatable, Sendable {
    case offline
    case online
    case onTrip(rideId: String)
}

struct WalletSnapshot: Equatable, Sendable {
    var balance: Money
    var transactions: [WalletTransaction]
}

enum PaymentOutcome: Equatable, Sendable {
    case succeeded
    case failed(reason: String)
    /// Cash: the driver must confirm collection; the ride turns PAID when the backend records it.
    case awaitingCashConfirmation
}

struct EarningsReport: Equatable, Sendable {
    let gross: Money
    let commission: Money
    let net: Money
    let trips: Int
    let distanceMeters: Int
    let onlineSeconds: Int
    let rating: Double
    let daily: [EarningsCalculator.DailyPoint]
}

enum EarningsRange: String, CaseIterable, Identifiable, Sendable {
    case today = "Today", week = "Week", month = "Month"
    var id: String { rawValue }

    func interval(now: Date = Date(), calendar: Calendar = .current) -> DateInterval {
        let startOfToday = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now
        switch self {
        case .today: return DateInterval(start: startOfToday, end: end)
        case .week: return DateInterval(start: calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday, end: end)
        case .month: return DateInterval(start: calendar.date(byAdding: .day, value: -29, to: startOfToday) ?? startOfToday, end: end)
        }
    }
}

struct SupportTicketDraft: Sendable {
    enum Category: String, CaseIterable, Identifiable, Sendable {
        case safety = "SAFETY", payment = "PAYMENT", driverBehaviour = "DRIVER_BEHAVIOUR", lostItem = "LOST_ITEM", appIssue = "APP_ISSUE", other = "OTHER"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .safety: return "Safety concern"
            case .payment: return "Payment issue"
            case .driverBehaviour: return "Driver behaviour"
            case .lostItem: return "Lost item"
            case .appIssue: return "App issue"
            case .other: return "Other"
            }
        }
    }
    var rideId: String?
    var category: Category
    var message: String
}

/// Receipt data rendered to PDF on-device.
struct RideReceipt: Equatable, Sendable {
    let receiptNumber: String
    let ride: Ride
    let issuedAt: Date
}
