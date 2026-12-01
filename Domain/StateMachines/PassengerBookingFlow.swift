import Foundation
import RideSyncKit

/// UI-level booking flow for the passenger home screen. Server ride states (RideStatus) drive the
/// later phases; this enum only adds the pre-booking steps and post-ride steps that live on-device.
enum PassengerBookingPhase: Equatable, Sendable {
    case idle
    case choosingRide          // destination picked, showing categories + fare
    case requesting            // waiting for backend confirmation of the booking
    case active(rideId: String)
    case payment(rideId: String)
    case rating(rideId: String)

    var isInRide: Bool {
        switch self {
        case .active, .payment, .rating, .requesting: return true
        default: return false
        }
    }

    /// Maps a server ride into the corresponding UI phase.
    static func phase(for ride: Ride) -> PassengerBookingPhase {
        switch ride.status {
        case .requested, .matching, .driverAssigned, .driverEnRoute, .driverArrived, .inProgress:
            return .active(rideId: ride.id)
        case .completed, .paymentPending:
            return .payment(rideId: ride.id)
        case .paid:
            return ride.passengerRating == nil ? .rating(rideId: ride.id) : .idle
        case .cancelled:
            return (ride.cancellationFee ?? .zero) > .zero && ride.paymentStatus != .succeeded ? .payment(rideId: ride.id) : .idle
        case .expired, .matchFailed:
            return .idle
        }
    }
}

/// Driver home screen phase derived from availability and the active ride.
enum DriverPhase: Equatable, Sendable {
    case needsOnboarding
    case awaitingVerification(DriverVerificationStatus)
    case offline
    case online
    case offer(RideOffer)
    case trip(Ride)

    static func phase(profile: DriverProfile?, online: Bool, offer: RideOffer?, activeRide: Ride?) -> DriverPhase {
        guard let profile else { return .needsOnboarding }
        guard profile.vehicle != nil else { return .needsOnboarding }
        guard profile.verificationStatus == .verified else { return .awaitingVerification(profile.verificationStatus) }
        if let activeRide, activeRide.status.isActive || activeRide.status == .paymentPending || activeRide.status == .completed {
            return .trip(activeRide)
        }
        if let offer, online { return .offer(offer) }
        return online ? .online : .offline
    }
}
