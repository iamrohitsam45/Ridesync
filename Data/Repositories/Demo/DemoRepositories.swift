import Foundation
import RideSyncKit

/// Bridges an actor-registered observer into an AsyncStream with automatic cleanup on termination.
enum StreamBridge {
    static func stream<T: Sendable>(
        register: @escaping @Sendable (UUID, AsyncStream<T>.Continuation) async -> Void,
        unregister: @escaping @Sendable (UUID) async -> Void
    ) -> AsyncStream<T> {
        AsyncStream { continuation in
            let token = UUID()
            let task = Task { await register(token, continuation) }
            continuation.onTermination = { _ in
                task.cancel()
                Task { await unregister(token) }
            }
        }
    }
}

// MARK: - Auth

struct DemoAuthRepository: AuthRepository {
    let backend: DemoBackend

    func authStates() -> AsyncStream<AuthState> {
        let backend = self.backend
        return StreamBridge.stream(register: { await backend.addAuthObserver($0, $1) }, unregister: { await backend.removeAuthObserver($0) })
    }
    func signIn(email: String, password: String) async throws { try await backend.signIn(email: email, password: password) }
    func register(fullName: String, email: String, password: String) async throws { try await backend.register(fullName: fullName, email: email, password: password) }
    func sendPasswordReset(email: String) async throws {
        try Validator.email(email)
        try await backend.checkNetwork()
    }
    func sendEmailVerification() async throws { try await backend.checkNetwork() }
    func refreshEmailVerification() async throws -> Bool { await backend.simulateEmailVerified() }
    func completeProfile(fullName: String, phone: String, role: UserRole) async throws { try await backend.completeProfile(fullName: fullName, phone: phone, role: role) }
    func startPhoneSignIn(phoneE164: String) async throws -> String {
        _ = try Validator.normalizedIndianPhone(phoneE164)
        try await backend.checkNetwork()
        return "demo-verification"
    }
    func confirmPhoneSignIn(verificationID: String, code: String) async throws { try await backend.confirmPhone(code: code) }
    func signInWithApple(idToken: String, rawNonce: String, fullName: PersonNameComponents?) async throws {
        throw AppError.unsupported("Sign in with Apple requires Firebase configuration. Use a demo account in Demo mode.")
    }
    func updateTrustedContacts(_ contacts: [TrustedContact]) async throws { try await backend.updateTrustedContacts(contacts) }
    func signOut() async throws { await backend.signOut() }
    func deleteAccount() async throws { try await backend.deleteAccount() }
    func signInDemo(role: UserRole) async throws { try await backend.signInDemo(role: role) }
}

// MARK: - Rides

struct DemoRideRepository: RideRepository {
    let backend: DemoBackend

    func nearbyVehicles(around point: GeoPoint, category: RideCategory?) -> AsyncStream<[VehiclePosition]> {
        let backend = self.backend
        return StreamBridge.stream(register: { await backend.addVehicleObserver($0, category: category, center: point, $1) },
                                   unregister: { await backend.removeVehicleObserver($0) })
    }
    func estimateFares(pickup: Place, destination: Place, route: PlannedRoute, promoCode: String?) async throws -> FareQuote {
        try await backend.estimate(route: route, promoCode: promoCode)
    }
    func validatePromo(code: String) async throws -> Promotion { try await backend.promotion(for: code) }
    func requestRide(_ draft: RideRequestDraft) async throws -> Ride { try await backend.requestRide(draft) }
    func observeRide(id: String) -> AsyncThrowingStream<Ride, Error> {
        let backend = self.backend
        return AsyncThrowingStream { continuation in
            let token = UUID()
            let task = Task { await backend.addRideObserver(id, token, continuation) }
            continuation.onTermination = { _ in
                task.cancel()
                Task { await backend.removeRideObserver(id, token) }
            }
        }
    }
    func observeDriverLocation(rideId: String) -> AsyncStream<DriverLocationUpdate> {
        let backend = self.backend
        return StreamBridge.stream(register: { await backend.addLocationObserver(rideId, $0, $1) },
                                   unregister: { await backend.removeLocationObserver(rideId, $0) })
    }
    func activeRide() async throws -> Ride? { try await backend.activePassengerRide() }
    func rideOTP(rideId: String) async throws -> String { try await backend.otp(rideId: rideId) }
    func cancelRide(id: String, reason: String?) async throws -> Money { try await backend.cancel(rideId: id, reason: reason) }
    func rateDriver(_ rating: DriverRating) async throws { try await backend.rate(rating) }
    func rideHistory() async throws -> [Ride] { try await backend.history() }
}

// MARK: - Driver

struct DemoDriverRepository: DriverRepository {
    let backend: DemoBackend

    func driverProfile() async throws -> DriverProfile? { try await backend.driverProfile() }
    func registerDriver(fullName: String, phone: String, licenseNumber: String) async throws -> DriverProfile {
        try await backend.registerDriver(fullName: fullName, phone: phone, licenseNumber: licenseNumber)
    }
    func registerVehicle(_ vehicle: Vehicle) async throws -> DriverProfile { try await backend.registerVehicle(vehicle) }
    func uploadDocument(name: String, data: Data) async throws { try await backend.uploadDocument(name: name, byteCount: data.count) }
    func setAvailability(online: Bool, location: GeoPoint?) async throws { try await backend.setAvailability(online: online, location: location) }
    func publishLocation(_ location: GeoPoint, heading: Double, speed: Double, accuracy: Double) async throws {
        await backend.publishDriverLocation(location, heading: heading)
    }
    func incomingOffers() -> AsyncStream<RideOffer?> {
        let backend = self.backend
        return StreamBridge.stream(register: { await backend.addOfferObserver($0, $1) }, unregister: { await backend.removeOfferObserver($0) })
    }
    func accept(offer: RideOffer) async throws -> Ride { try await backend.accept(rideId: offer.rideId) }
    func reject(offer: RideOffer) async throws { try await backend.reject(rideId: offer.rideId) }
    func observeActiveRide() -> AsyncStream<Ride?> {
        let backend = self.backend
        return StreamBridge.stream(register: { await backend.addActiveRideObserver($0, $1) }, unregister: { await backend.removeActiveRideObserver($0) })
    }
    func beginPickup(rideId: String) async throws { try await backend.beginPickup(rideId: rideId) }
    func confirmArrival(rideId: String) async throws { try await backend.confirmArrival(rideId: rideId) }
    func verifyOTP(rideId: String, code: String) async throws -> OTPVerificationResult { try await backend.verifyOTP(rideId: rideId, code: code) }
    func startRide(rideId: String) async throws { try await backend.startRide(rideId: rideId) }
    func completeRide(rideId: String) async throws -> Ride { try await backend.completeDriverRide(rideId: rideId) }
    func confirmCashCollected(rideId: String) async throws { try await backend.confirmCash(rideId: rideId) }
    func cancelRide(rideId: String, reason: String?) async throws { _ = try await backend.cancel(rideId: rideId, reason: reason) }
    func tripHistory() async throws -> [Ride] { try await backend.driverTrips() }
    func earnings(in range: EarningsRange) async throws -> EarningsReport { try await backend.earnings(range: range, calendar: .current) }
}

// MARK: - Payments

struct DemoPaymentRepository: PaymentRepository {
    let backend: DemoBackend
    func wallet() async throws -> WalletSnapshot { try await backend.walletSnapshot() }
    func topUp(amount: Money, idempotencyKey: String) async throws -> WalletSnapshot { try await backend.topUp(amount: amount, key: idempotencyKey) }
    func pay(rideId: String, method: PaymentMethod, idempotencyKey: String) async throws -> PaymentOutcome {
        try await backend.pay(rideId: rideId, method: method, key: idempotencyKey)
    }
    func receipt(rideId: String) async throws -> RideReceipt { try await backend.receipt(rideId: rideId) }
}

// MARK: - Messaging

struct DemoMessagingRepository: MessagingRepository {
    let backend: DemoBackend
    func messages(rideId: String) -> AsyncStream<[ChatMessage]> {
        let backend = self.backend
        return StreamBridge.stream(register: { await backend.addMessageObserver(rideId, $0, $1) }, unregister: { await backend.removeMessageObserver(rideId, $0) })
    }
    func send(rideId: String, text: String, clientId: String) async throws { try await backend.send(rideId: rideId, text: text, clientId: clientId) }
    func markRead(rideId: String, messageIds: [String]) async throws { await backend.markRead(rideId: rideId, ids: messageIds) }
    func setTyping(rideId: String, isTyping: Bool) async {}
    func counterpartTyping(rideId: String) -> AsyncStream<Bool> {
        let backend = self.backend
        return StreamBridge.stream(register: { await backend.addTypingObserver(rideId, $0, $1) }, unregister: { await backend.removeTypingObserver(rideId, $0) })
    }
}

// MARK: - Account data

struct DemoAccountDataRepository: AccountDataRepository {
    let backend: DemoBackend
    func savedPlaces() async throws -> [SavedPlace] { try await backend.savedPlacesList() }
    func save(place: SavedPlace) async throws { try await backend.save(place: place) }
    func removeSavedPlace(id: String) async throws { try await backend.removeSavedPlace(id: id) }
    func notifications() -> AsyncStream<[AppNotification]> {
        let backend = self.backend
        return StreamBridge.stream(register: { await backend.addNotificationObserver($0, $1) }, unregister: { await backend.removeNotificationObserver($0) })
    }
    func markNotificationRead(id: String) async throws { try await backend.markNotificationRead(id: id) }
    func createSupportTicket(_ draft: SupportTicketDraft) async throws -> String { try await backend.createTicket(draft) }
}
