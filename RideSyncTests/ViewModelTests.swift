import XCTest
import RideSyncKit
@testable import RideSync

/// ViewModel tests run against the Demo repositories (no network, deterministic clock).
@MainActor
final class ViewModelTests: XCTestCase {
    private func makeContainer() -> DependencyContainer {
        DependencyContainer(configuration: AppConfiguration(environment: .demo, city: .bengaluru, firebaseConfigPresent: false,
                                                            fallbackReason: nil, isUITesting: true, emulatorHost: "127.0.0.1"),
                            inMemoryCache: true)
    }

    func testAuthViewModelRegistrationValidation() async {
        let model = AuthViewModel(auth: makeContainer().auth)
        model.fullName = "R"
        model.email = "bad"
        model.password = "short"
        model.confirmPassword = "different"
        XCTAssertFalse(model.validateRegistration())
        XCTAssertNotNil(model.fieldErrors[.name])
        XCTAssertNotNil(model.fieldErrors[.email])
        XCTAssertNotNil(model.fieldErrors[.password])
        XCTAssertNotNil(model.fieldErrors[.confirmPassword])
        XCTAssertNotNil(model.fieldErrors[.terms])

        model.fullName = "Rohit S"
        model.email = "rohit@ridesync.demo"
        model.password = "RideSync2026"
        model.confirmPassword = "RideSync2026"
        model.acceptedTerms = true
        XCTAssertTrue(model.validateRegistration())
    }

    func testAuthViewModelSignInShowsErrorForWrongPassword() async {
        let model = AuthViewModel(auth: makeContainer().auth)
        model.email = DemoFixtures.passengerEmail
        model.password = "nope-wrong1"
        await model.signIn()
        XCTAssertEqual(model.errorMessage, "Incorrect email or password.")
        XCTAssertFalse(model.isLoading)
    }

    func testPassengerBookingFlowReachesActiveRide() async throws {
        let container = makeContainer()
        try await container.auth.signInDemo(role: .passenger)
        guard let backend = container.demoBackend, let user = await backend.authState().user else { return XCTFail("no demo user") }
        let model = PassengerHomeViewModel(user: user, container: container)
        model.setPickup(CityConfiguration.bengaluru.popularPlaces[0])
        await model.selectDestination(CityConfiguration.bengaluru.popularPlaces[1])
        XCTAssertEqual(model.phase, .choosingRide)
        XCTAssertEqual(model.quote?.estimates.count, RideCategory.allCases.count)
        let firstKey = model.bookingKey
        model.selectedCategory = .auto
        await model.requestRide()
        guard case .active(let rideId) = model.phase else { return XCTFail("expected active phase, got \(model.phase)") }
        XCTAssertEqual(model.ride?.category, .auto)
        XCTAssertEqual(model.ride?.idempotencyKey, firstKey)
        let stored = await backend.world.rides[rideId]
        XCTAssertEqual(stored?.status, .matching)
    }

    func testBookingFailureKeepsIdempotencyKeyForRetry() async throws {
        let container = makeContainer()
        try await container.auth.signInDemo(role: .passenger)
        guard let backend = container.demoBackend, let user = await backend.authState().user else { return XCTFail("no demo user") }
        let model = PassengerHomeViewModel(user: user, container: container)
        model.setPickup(CityConfiguration.bengaluru.popularPlaces[0])
        await model.selectDestination(CityConfiguration.bengaluru.popularPlaces[2])
        let key = model.bookingKey
        var settings = await backend.currentSettings()
        settings.simulateNetworkFailure = true
        await backend.updateSettings(settings)
        await model.requestRide()
        XCTAssertEqual(model.phase, .choosingRide, "unconfirmed booking must not be shown as successful")
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.bookingKey, key, "retry must reuse the same idempotency key")
    }

    func testChatViewModelOptimisticSendAndValidation() async throws {
        let container = makeContainer()
        let model = ChatViewModel(rideId: "missing", currentUserId: "u", repository: container.messaging)
        model.draft = "   "
        await model.send()
        XCTAssertEqual(model.errorMessage, ValidationError.emptyMessage.description)
        model.draft = "Hello"
        await model.send()
        XCTAssertEqual(model.displayed.last?.delivery, .failed, "send to unknown ride fails and is marked for retry")
    }

    func testDeepLinkParsing() {
        XCTAssertEqual(DeepLink(url: URL(string: "ridesync://book")!), .book(placeId: nil))
        XCTAssertEqual(DeepLink(url: URL(string: "ridesync://book?place=blr-hsr")!), .book(placeId: "blr-hsr"))
        XCTAssertEqual(DeepLink(url: URL(string: "ridesync://ride/abc")!), .ride(id: "abc"))
        XCTAssertNil(DeepLink(url: URL(string: "https://example.com")!))
    }

    func testLocalCacheRoundTrip() throws {
        let cache = LocalCache(inMemory: true)
        let fare = try FareEngine().estimate(category: .mini, distanceMeters: 2000, durationSeconds: 400)
        let place = CityConfiguration.bengaluru.popularPlaces[0]
        let ride = Ride(id: "r1", passengerId: "p", passengerName: "P", category: .mini, pickup: place, destination: place, status: .paid,
                        estimatedFare: fare, paymentMethod: .upi, idempotencyKey: "k", createdAt: Date())
        cache.cache(rides: [ride], ownerId: "p")
        cache.cache(rides: [ride], ownerId: "p") // upsert, no duplicate
        XCTAssertEqual(cache.cachedRides(ownerId: "p").map(\.id), ["r1"])
        cache.addRecent(place, ownerId: "p")
        XCTAssertEqual(cache.recents(ownerId: "p").first?.name, place.name)
        cache.clearAll()
        XCTAssertTrue(cache.cachedRides(ownerId: "p").isEmpty)
    }
}
