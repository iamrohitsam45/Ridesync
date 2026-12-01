import Foundation
import RideSyncKit

/// Validates a booking and guarantees retry-safe submission (same idempotency key on every retry).
struct BookRideUseCase: Sendable {
    let rides: RideRepository
    let retry: RetryPolicy

    init(rides: RideRepository, retry: RetryPolicy = RetryPolicy()) {
        self.rides = rides
        self.retry = retry
    }

    func execute(_ draft: RideRequestDraft) async throws -> Ride {
        guard draft.pickup.coordinate.isValid, draft.destination.coordinate.isValid else {
            throw AppError.validation("Choose a valid pickup and destination.")
        }
        guard Geo.distanceMeters(draft.pickup.coordinate, draft.destination.coordinate) >= 100 else {
            throw AppError.validation("Pickup and destination are too close.")
        }
        let rides = self.rides
        return try await retry.run { try await rides.requestRide(draft) }
    }
}

/// Pays for a completed ride with retry-safe idempotency.
struct PayForRideUseCase: Sendable {
    let payments: PaymentRepository

    func execute(rideId: String, method: PaymentMethod, idempotencyKey: String) async throws -> PaymentOutcome {
        let payments = self.payments
        return try await RetryPolicy(maxAttempts: 2).run {
            try await payments.pay(rideId: rideId, method: method, idempotencyKey: idempotencyKey)
        }
    }
}
