import XCTest
import RideSyncKit
#if canImport(RideSync)
@testable import RideSync
#else
@testable import AppCore
#endif

final class UseCaseTests: XCTestCase {
    private let city = CityConfiguration.bengaluru

    actor Attempts { var count = 0; func next() -> Int { count += 1; return count } }

    func testRetryPolicyRetriesOnlyRetryableErrors() async throws {
        let policy = RetryPolicy(maxAttempts: 3, baseDelay: 0.001, maxDelay: 0.002)
        let attempts = Attempts()
        let value = try await policy.run { () async throws -> Int in
            let n = await attempts.next()
            if n < 3 { throw AppError.network }
            return n
        }
        XCTAssertEqual(value, 3)

        let validation = Attempts()
        do {
            _ = try await policy.run { () async throws -> Int in
                _ = await validation.next()
                throw AppError.validation("bad")
            }
            XCTFail("expected throw")
        } catch {
            XCTAssertEqual(error as? AppError, .validation("bad"))
        }
        let validationCount = await validation.count
        XCTAssertEqual(validationCount, 1, "non-retryable errors are not retried")
        XCTAssertLessThanOrEqual(RetryPolicy(baseDelay: 1, maxDelay: 4).delay(forAttempt: 10), 4 * 1.2)
    }

    func testAppErrorMapping() {
        XCTAssertEqual(AppError.from(ValidationError.invalidPhone), .validation(ValidationError.invalidPhone.description))
        XCTAssertEqual(AppError.from(URLError(.notConnectedToInternet)), .network)
        if case .conflict = AppError.from(RideTransitionError.alreadyTerminal(.paid)) {} else { XCTFail("expected conflict") }
        if case .paymentFailed = AppError.from(WalletError.insufficientFunds(balance: .zero, required: .rupees(1))) {} else { XCTFail("expected paymentFailed") }
        XCTAssertTrue(AppError.network.isRetryable)
        XCTAssertFalse(AppError.permissionDenied.isRetryable)
        XCTAssertNotNil(AppError.rateLimited.errorDescription)
    }

    func testBookRideUseCaseValidatesPlacesBeforeCallingBackend() async throws {
        let backend = DemoBackend(city: city, seed: 1, persistenceURL: nil, startDate: Date(timeIntervalSince1970: 1_800_000_000))
        try await backend.signInDemo(role: .passenger)
        let useCase = BookRideUseCase(rides: DemoRideRepository(backend: backend), retry: RetryPolicy(maxAttempts: 1))
        let a = city.popularPlaces[0]
        let path = RoutePath(points: [a.coordinate, a.coordinate])
        let tooClose = RideRequestDraft(pickup: a, destination: a, category: .mini, paymentMethod: .cash,
                                        route: PlannedRoute(path: path, distanceMeters: 0, durationSeconds: 0), promoCode: nil, idempotencyKey: "x")
        do {
            _ = try await useCase.execute(tooClose)
            XCTFail("expected validation error")
        } catch {
            XCTAssertEqual(error as? AppError, .validation("Pickup and destination are too close."))
        }
        let b = city.popularPlaces[4]
        let route = RoutePath.simulated(from: a.coordinate, to: b.coordinate)
        let ok = RideRequestDraft(pickup: a, destination: b, category: .bike, paymentMethod: .cash,
                                  route: PlannedRoute(path: route, distanceMeters: Int(route.totalMeters), durationSeconds: 1_800), promoCode: "WELCOME50", idempotencyKey: "y")
        let ride = try await useCase.execute(ok)
        XCTAssertEqual(ride.estimatedFare.promoCode, "WELCOME50")
        XCTAssertTrue(ride.routeIsSimulated)
    }

    func testPayForRideUseCase() async throws {
        let backend = DemoBackend(city: city, seed: 3, persistenceURL: nil, startDate: Date(timeIntervalSince1970: 1_800_000_000))
        try await backend.signInDemo(role: .passenger)
        let route = RoutePath.simulated(from: city.popularPlaces[0].coordinate, to: city.popularPlaces[2].coordinate)
        let ride = try await backend.requestRide(RideRequestDraft(pickup: city.popularPlaces[0], destination: city.popularPlaces[2], category: .mini,
                                                                  paymentMethod: .cash, route: PlannedRoute(path: route, distanceMeters: Int(route.totalMeters), durationSeconds: 900),
                                                                  promoCode: nil, idempotencyKey: "pay-uc"))
        await backend.advance(seconds: 70)
        let outcome = try await PayForRideUseCase(payments: DemoPaymentRepository(backend: backend)).execute(rideId: ride.id, method: .cash, idempotencyKey: "k")
        XCTAssertEqual(outcome, .succeeded)
    }

    func testDriverPhaseDerivation() throws {
        let vehicle = Vehicle(id: "v", make: "M", model: "S", color: "W", registrationNumber: "KA01AB1234", category: .mini, year: 2022)
        var profile = DriverProfile(id: "d", fullName: "D", phone: "+919900112233", licenseNumber: "KA0120190012345", verificationStatus: .pending, vehicle: nil)
        XCTAssertEqual(DriverPhase.phase(profile: nil, online: false, offer: nil, activeRide: nil), .needsOnboarding)
        XCTAssertEqual(DriverPhase.phase(profile: profile, online: false, offer: nil, activeRide: nil), .needsOnboarding)
        profile.vehicle = vehicle
        XCTAssertEqual(DriverPhase.phase(profile: profile, online: true, offer: nil, activeRide: nil), .awaitingVerification(.pending))
        profile.verificationStatus = .verified
        XCTAssertEqual(DriverPhase.phase(profile: profile, online: false, offer: nil, activeRide: nil), .offline)
        XCTAssertEqual(DriverPhase.phase(profile: profile, online: true, offer: nil, activeRide: nil), .online)
        let offer = RideOffer(rideId: "r", category: .mini, pickupName: "P", pickupCoordinate: city.center, destinationName: "D",
                              distanceToPickupMeters: 500, etaSeconds: 120, estimatedFare: .rupees(150), tripDistanceMeters: 5_000,
                              passengerFirstName: "A", expiresAt: Date())
        XCTAssertEqual(DriverPhase.phase(profile: profile, online: true, offer: offer, activeRide: nil), .offer(offer))
        XCTAssertEqual(DriverPhase.phase(profile: profile, online: false, offer: offer, activeRide: nil), .offline, "offers ignored while offline")
        let fare = try FareEngine().estimate(category: .mini, distanceMeters: 1_000, durationSeconds: 200)
        let ride = Ride(id: "r", passengerId: "p", passengerName: "P", category: .mini, pickup: city.popularPlaces[0], destination: city.popularPlaces[1],
                        status: .inProgress, estimatedFare: fare, paymentMethod: .cash, idempotencyKey: "k", createdAt: Date())
        XCTAssertEqual(DriverPhase.phase(profile: profile, online: true, offer: offer, activeRide: ride), .trip(ride), "active trip wins over offers")
    }

    func testEarningsRangesAndCityConfiguration() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cal = Calendar(identifier: .gregorian)
        XCTAssertEqual(EarningsRange.today.interval(now: now, calendar: cal).duration, 86_400, accuracy: 3_600)
        XCTAssertEqual(EarningsRange.week.interval(now: now, calendar: cal).duration, 7 * 86_400, accuracy: 3_600)
        XCTAssertEqual(EarningsRange.month.interval(now: now, calendar: cal).duration, 30 * 86_400, accuracy: 3_600)
        XCTAssertTrue(city.contains(city.center))
        XCTAssertFalse(city.contains(GeoPoint(latitude: 19.07, longitude: 72.87)), "Mumbai is outside the Bengaluru region")
        XCTAssertEqual(city.popularPlaces.count, 10)
        let config = AppConfiguration.resolve()
        XCTAssertEqual(config.city, .bengaluru)
        XCTAssertEqual(AppEnvironmentKind.allCases.map(\.displayName), ["Demo", "Firebase Emulator", "Production"])
    }
}
