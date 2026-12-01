import Foundation
import RideSyncKit

/// Authentication and profile lifecycle.
protocol AuthRepository: Sendable {
    func authStates() -> AsyncStream<AuthState>
    func signIn(email: String, password: String) async throws
    func register(fullName: String, email: String, password: String) async throws
    func sendPasswordReset(email: String) async throws
    func sendEmailVerification() async throws
    /// Reloads the user and returns whether the email is now verified.
    func refreshEmailVerification() async throws -> Bool
    func completeProfile(fullName: String, phone: String, role: UserRole) async throws
    /// Returns a verification id for the SMS code.
    func startPhoneSignIn(phoneE164: String) async throws -> String
    func confirmPhoneSignIn(verificationID: String, code: String) async throws
    func signInWithApple(idToken: String, rawNonce: String, fullName: PersonNameComponents?) async throws
    func updateTrustedContacts(_ contacts: [TrustedContact]) async throws
    func signOut() async throws
    func deleteAccount() async throws
    /// Demo-only shortcut accounts. Firebase implementations throw `.unsupported`.
    func signInDemo(role: UserRole) async throws
}

/// Passenger-side ride operations.
protocol RideRepository: Sendable {
    func nearbyVehicles(around point: GeoPoint, category: RideCategory?) -> AsyncStream<[VehiclePosition]>
    func estimateFares(pickup: Place, destination: Place, route: PlannedRoute, promoCode: String?) async throws -> FareQuote
    func validatePromo(code: String) async throws -> Promotion
    func requestRide(_ draft: RideRequestDraft) async throws -> Ride
    func observeRide(id: String) -> AsyncThrowingStream<Ride, Error>
    func observeDriverLocation(rideId: String) -> AsyncStream<DriverLocationUpdate>
    func activeRide() async throws -> Ride?
    func rideOTP(rideId: String) async throws -> String
    func cancelRide(id: String, reason: String?) async throws -> Money
    func rateDriver(_ rating: DriverRating) async throws
    func rideHistory() async throws -> [Ride]
}

/// Driver-side operations.
protocol DriverRepository: Sendable {
    func driverProfile() async throws -> DriverProfile?
    func registerDriver(fullName: String, phone: String, licenseNumber: String) async throws -> DriverProfile
    func registerVehicle(_ vehicle: Vehicle) async throws -> DriverProfile
    func uploadDocument(name: String, data: Data) async throws
    func setAvailability(online: Bool, location: GeoPoint?) async throws
    func publishLocation(_ location: GeoPoint, heading: Double, speed: Double, accuracy: Double) async throws
    func incomingOffers() -> AsyncStream<RideOffer?>
    func accept(offer: RideOffer) async throws -> Ride
    func reject(offer: RideOffer) async throws
    func observeActiveRide() -> AsyncStream<Ride?>
    func beginPickup(rideId: String) async throws
    func confirmArrival(rideId: String) async throws
    func verifyOTP(rideId: String, code: String) async throws -> OTPVerificationResult
    func startRide(rideId: String) async throws
    func completeRide(rideId: String) async throws -> Ride
    func confirmCashCollected(rideId: String) async throws
    func cancelRide(rideId: String, reason: String?) async throws
    func tripHistory() async throws -> [Ride]
    func earnings(in range: EarningsRange) async throws -> EarningsReport
}

protocol PaymentRepository: Sendable {
    func wallet() async throws -> WalletSnapshot
    func topUp(amount: Money, idempotencyKey: String) async throws -> WalletSnapshot
    /// Creates (idempotently) and confirms a sandbox payment. Success is decided by the backend, never the client.
    func pay(rideId: String, method: PaymentMethod, idempotencyKey: String) async throws -> PaymentOutcome
    func receipt(rideId: String) async throws -> RideReceipt
}

protocol MessagingRepository: Sendable {
    func messages(rideId: String) -> AsyncStream<[ChatMessage]>
    func send(rideId: String, text: String, clientId: String) async throws
    func markRead(rideId: String, messageIds: [String]) async throws
    func setTyping(rideId: String, isTyping: Bool) async
    func counterpartTyping(rideId: String) -> AsyncStream<Bool>
}

protocol AccountDataRepository: Sendable {
    func savedPlaces() async throws -> [SavedPlace]
    func save(place: SavedPlace) async throws
    func removeSavedPlace(id: String) async throws
    func notifications() -> AsyncStream<[AppNotification]>
    func markNotificationRead(id: String) async throws
    func createSupportTicket(_ draft: SupportTicketDraft) async throws -> String
}
