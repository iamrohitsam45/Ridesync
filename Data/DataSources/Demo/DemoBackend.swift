import Foundation
import RideSyncKit

/// Deterministic, in-process simulation of the RideSync backend for Demo mode.
///
/// - All business rules come from RideSyncKit (state machine, fare engine, matcher, OTP, wallet ledger),
///   the same rules the Cloud Functions enforce.
/// - Time is a simulated clock advanced by `tick`, so tests can drive it deterministically with `advance(seconds:)`.
/// - The world is persisted as JSON so an active ride survives an app relaunch.
actor DemoBackend {
    // MARK: State
    var world: DemoWorld
    var settings = SimulationSettings()
    var fleet: [SimVehicle] = []
    var rng: SeededGenerator
    let city: CityConfiguration
    let fareEngine = FareEngine()
    let persistenceURL: URL?

    // Driver-mode transient state
    var driverOnline = false
    var driverLocation: GeoPoint
    var driverHeading: Double = 0
    var currentOffer: RideOffer?
    var secondsSinceLastOffer: Double = 0

    // Observers
    var authObservers: [UUID: AsyncStream<AuthState>.Continuation] = [:]
    var rideObservers: [String: [UUID: AsyncThrowingStream<Ride, Error>.Continuation]] = [:]
    var locationObservers: [String: [UUID: AsyncStream<DriverLocationUpdate>.Continuation]] = [:]
    var vehicleObservers: [UUID: (category: RideCategory?, center: GeoPoint, continuation: AsyncStream<[VehiclePosition]>.Continuation)] = [:]
    var offerObservers: [UUID: AsyncStream<RideOffer?>.Continuation] = [:]
    var activeRideObservers: [UUID: AsyncStream<Ride?>.Continuation] = [:]
    var messageObservers: [String: [UUID: AsyncStream<[ChatMessage]>.Continuation]] = [:]
    var typingObservers: [String: [UUID: AsyncStream<Bool>.Continuation]] = [:]
    var notificationObservers: [UUID: AsyncStream<[AppNotification]>.Continuation] = [:]

    private var tickTask: Task<Void, Never>?
    private var needsSave = false

    init(city: CityConfiguration = .bengaluru, seed: UInt64 = 2026, persistenceURL: URL? = nil, startDate: Date = Date()) {
        self.city = city
        self.rng = SeededGenerator(seed: seed)
        self.persistenceURL = persistenceURL
        self.driverLocation = city.center
        if let url = persistenceURL, let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder.demo.decode(DemoWorld.self, from: data), saved.schemaVersion == 1 {
            var restored = saved
            restored.clock = max(saved.clock, startDate)
            self.world = restored
        } else {
            self.world = DemoBackend.seededWorld(city: city, now: startDate)
        }
        self.fleet = DemoBackend.makeFleet(city: city, seed: seed)
        // Re-attach fleet vehicles to restored active rides.
        for (rideId, sim) in world.sim {
            if let vid = sim.vehicleId, let idx = fleet.firstIndex(where: { $0.id == vid }), world.rides[rideId]?.status.isActive == true {
                fleet[idx].busyRideId = rideId
                if let loc = sim.driverLocation { fleet[idx].position = loc }
            }
        }
    }

    // MARK: Clock

    /// Starts real-time ticking (4 Hz). Not used in unit tests, which call `advance(seconds:)`.
    func startTicking() {
        guard tickTask == nil else { return }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                await self?.tick(dt: 0.25)
            }
        }
    }

    func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }

    /// Deterministically advances simulated time.
    func advance(seconds: Double, step: Double = 0.25) {
        var remaining = seconds
        while remaining > 0 {
            let dt = min(step, remaining)
            tick(dt: dt)
            remaining -= dt
        }
    }

    var now: Date { world.clock }

    func updateSettings(_ newValue: SimulationSettings) { settings = newValue }
    func currentSettings() -> SimulationSettings { settings }

    /// Throws when the developer panel simulates a network outage.
    func checkNetwork() throws {
        if settings.simulateNetworkFailure { throw AppError.network }
    }

    func nextId(_ prefix: String) -> String {
        world.counter += 1
        return "\(prefix)-\(world.counter)-\(UInt32.random(in: 1000...9999, using: &rng))"
    }

    // MARK: Persistence

    func markDirty() { needsSave = true }

    func saveIfNeeded() {
        guard needsSave, let url = persistenceURL else { return }
        needsSave = false
        do {
            let data = try JSONEncoder.demo.encode(world)
            #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: url, options: [.atomic])
            #endif
        } catch {
            needsSave = true
        }
    }

    func resetWorld() {
        world = DemoBackend.seededWorld(city: city, now: Date())
        fleet = DemoBackend.makeFleet(city: city, seed: 2026)
        driverOnline = false
        currentOffer = nil
        markDirty()
        saveIfNeeded()
        broadcastAuth()
        broadcastOffer()
        broadcastActiveRide()
    }

    // MARK: Fleet

    static func makeFleet(city: CityConfiguration, seed: UInt64) -> [SimVehicle] {
        var rng = SeededGenerator(seed: seed &+ 99)
        let layout: [RideCategory] = [.bike, .bike, .bike, .auto, .auto, .auto, .mini, .mini, .mini, .premium, .premium, .xl]
        return layout.enumerated().map { index, category in
            let start = randomPoint(near: city.center, maxMeters: 3_500, rng: &rng)
            let end = randomPoint(near: city.center, maxMeters: 3_500, rng: &rng)
            let options = DemoFixtures.makes[category] ?? [("Maruti", "Swift")]
            let make = options[index % options.count]
            let vehicle = Vehicle(id: "veh-\(index)", make: make.0, model: make.1, color: DemoFixtures.colors[index % DemoFixtures.colors.count],
                                  registrationNumber: String(format: "KA%02d%@%04d", 1 + index % 50, ["MX", "AB", "EZ", "KT"][index % 4], 1000 + index * 377 % 9000),
                                  category: category, year: 2019 + index % 6)
            let route = RoutePath.simulated(from: start, to: end, seed: seed &+ UInt64(index))
            return SimVehicle(id: "fleet-\(index)", driverName: DemoFixtures.fleetNames[index % DemoFixtures.fleetNames.count],
                              rating: 4.5 + Double(index % 5) / 10, phone: "+9198450\(String(format: "%05d", 10_000 + index * 731))",
                              vehicle: vehicle, route: route, progress: Double(index) / 12, position: start, heading: 0, busyRideId: nil)
        }
    }

    static func randomPoint<G: RandomNumberGenerator>(near center: GeoPoint, maxMeters: Double, minMeters: Double = 0, rng: inout G) -> GeoPoint {
        Geo.destination(from: center, distanceMeters: Double.random(in: minMeters...maxMeters, using: &rng), bearingDegrees: Double.random(in: 0..<360, using: &rng))
    }

    /// Visual speed for roaming vehicles (m/s); boosted so movement is visible at city zoom.
    func visualSpeed(for category: RideCategory) -> Double {
        category.averageSpeedKmh / 3.6 * 4 * settings.speedMultiplier
    }

    // MARK: Seed data

    static func seededWorld(city: CityConfiguration, now: Date) -> DemoWorld {
        var world = DemoWorld(clock: now)
        let passenger = UserProfile(id: DemoFixtures.passengerId, fullName: "Aarav Sharma", email: DemoFixtures.passengerEmail,
                                    phone: "+919845012345", role: .passenger, isEmailVerified: true, acceptedTermsAt: now, rating: 4.9,
                                    trustedContacts: [TrustedContact(id: "tc-1", name: "Isha Sharma", phone: "+919876543210")], createdAt: now)
        let driver = UserProfile(id: DemoFixtures.driverId, fullName: "Priya Nair", email: DemoFixtures.driverEmail,
                                 phone: "+919900112233", role: .driver, isEmailVerified: true, acceptedTermsAt: now, rating: 4.8, createdAt: now)
        world.accounts[passenger.id] = DemoAccount(profile: passenger, password: DemoFixtures.password, profileCompleted: true)
        world.accounts[driver.id] = DemoAccount(profile: driver, password: DemoFixtures.password, profileCompleted: true)
        world.driverProfiles[driver.id] = DriverProfile(id: driver.id, fullName: driver.fullName, phone: "+919900112233", licenseNumber: "KA0120190012345",
                                                        verificationStatus: .verified, vehicle: DemoFixtures.driverVehicle, rating: 4.8,
                                                        completedTrips: 0, uploadedDocuments: ["Driving licence", "Vehicle RC", "Insurance"])
        var ledger = WalletLedger()
        _ = try? ledger.apply(WalletTransaction(id: "seed-topup", kind: .topUp, amount: .rupees(500), createdAt: now.addingTimeInterval(-86_400 * 3), reference: "Welcome credit (demo)"))
        world.wallets[passenger.id] = ledger
        world.wallets[driver.id] = WalletLedger()
        let places = city.popularPlaces
        if places.count > 3 {
            world.savedPlaces[passenger.id] = [SavedPlace(kind: .home, place: places[7]), SavedPlace(kind: .work, place: places[3])]
        }
        world.notifications[passenger.id] = [AppNotification(id: "n-welcome", title: "Welcome to RideSync", body: "You're in Demo mode — every ride, driver and payment is simulated.", createdAt: now)]
        world.notifications[driver.id] = [AppNotification(id: "n-verified", title: "You're verified", body: "Go online to start receiving simulated ride requests.", createdAt: now)]

        // Historical rides so history, receipts and earnings charts have data.
        var rng = SeededGenerator(seed: 7)
        let engine = FareEngine()
        for i in 0..<26 {
            let isDriverHistory = i >= 4
            let category: RideCategory = isDriverHistory ? .mini : [.mini, .auto, .bike, .premium][i % 4]
            let pickup = places[i % places.count], destination = places[(i * 3 + 1) % places.count]
            guard pickup.id != destination.id else { continue }
            let distance = Int(Geo.distanceMeters(pickup.coordinate, destination.coordinate) * 1.3)
            let duration = Int(Double(distance) / (category.averageSpeedKmh / 3.6))
            guard let fare = try? engine.estimate(category: category, distanceMeters: min(distance, 60_000), durationSeconds: min(duration, 7_200)) else { continue }
            let daysAgo = isDriverHistory ? Double((i - 4) % 28) + Double.random(in: 0...0.8, using: &rng) : Double(i * 2 + 1)
            let completed = now.addingTimeInterval(-daysAgo * 86_400 - 3_600)
            let driverSnapshot = isDriverHistory
                ? AssignedDriver(driverId: driver.id, name: driver.fullName, rating: 4.8, vehicle: DemoFixtures.driverVehicle, phoneMasked: "+91 99•••••233")
                : AssignedDriver(driverId: "fleet-\(i)", name: DemoFixtures.fleetNames[i], rating: 4.7, vehicle: DemoFixtures.driverVehicle, phoneMasked: "+91 98•••••\(100 + i)")
            let ride = Ride(id: "hist-\(i)", passengerId: isDriverHistory ? "sim-passenger-\(i)" : passenger.id,
                            passengerName: isDriverHistory ? DemoFixtures.passengerNames[i % DemoFixtures.passengerNames.count] : passenger.fullName,
                            driver: driverSnapshot, category: category, pickup: pickup, destination: destination, status: .paid,
                            estimatedFare: fare, finalFare: fare, paymentMethod: [.upi, .cash, .wallet, .card][i % 4], paymentStatus: .succeeded,
                            idempotencyKey: "hist-\(i)", createdAt: completed.addingTimeInterval(-Double(duration) - 600),
                            assignedAt: completed.addingTimeInterval(-Double(duration) - 420), startedAt: completed.addingTimeInterval(-Double(duration)),
                            completedAt: completed, events: [], passengerRating: 5, routeIsSimulated: true)
            world.rides[ride.id] = ride
        }
        world.driverOnlineSeconds[driver.id] = 3_600 * 42
        return world
    }

    // MARK: Observation helpers

    var currentUserId: String? { world.currentUserId }

    func requireUser() throws -> UserProfile {
        guard let id = world.currentUserId, let account = world.accounts[id] else { throw AppError.unauthenticated }
        return account.profile
    }

    func authState() -> AuthState {
        guard let id = world.currentUserId, let account = world.accounts[id] else { return .signedOut }
        if !account.profile.isEmailVerified { return .needsEmailVerification(email: account.profile.email) }
        if !account.profileCompleted { return .needsProfile(uid: id, email: account.profile.email, suggestedName: account.profile.fullName) }
        return .signedIn(account.profile)
    }

    func broadcastAuth() {
        let state = authState()
        authObservers.values.forEach { $0.yield(state) }
    }

    func addAuthObserver(_ token: UUID, _ continuation: AsyncStream<AuthState>.Continuation) {
        authObservers[token] = continuation
        continuation.yield(authState())
    }
    func removeAuthObserver(_ token: UUID) { authObservers[token] = nil }

    func publish(ride: Ride) {
        world.rides[ride.id] = ride
        rideObservers[ride.id]?.values.forEach { $0.yield(ride) }
        if ride.driver?.driverId == world.currentUserId || ride.driver?.driverId == DemoFixtures.driverId { broadcastActiveRide() }
        markDirty()
        saveIfNeeded()
    }

    func addRideObserver(_ id: String, _ token: UUID, _ continuation: AsyncThrowingStream<Ride, Error>.Continuation) {
        rideObservers[id, default: [:]][token] = continuation
        if let ride = world.rides[id] { continuation.yield(ride) } else { continuation.finish(throwing: AppError.notFound("Ride not found")) }
    }
    func removeRideObserver(_ id: String, _ token: UUID) { rideObservers[id]?[token] = nil }

    func addLocationObserver(_ id: String, _ token: UUID, _ continuation: AsyncStream<DriverLocationUpdate>.Continuation) {
        locationObservers[id, default: [:]][token] = continuation
        if let update = locationUpdate(for: id) { continuation.yield(update) }
    }
    func removeLocationObserver(_ id: String, _ token: UUID) { locationObservers[id]?[token] = nil }

    func addVehicleObserver(_ token: UUID, category: RideCategory?, center: GeoPoint, _ continuation: AsyncStream<[VehiclePosition]>.Continuation) {
        vehicleObservers[token] = (category, center, continuation)
        continuation.yield(visibleVehicles(category: category, center: center))
    }
    func removeVehicleObserver(_ token: UUID) { vehicleObservers[token] = nil }

    func addOfferObserver(_ token: UUID, _ continuation: AsyncStream<RideOffer?>.Continuation) {
        offerObservers[token] = continuation
        continuation.yield(currentOffer)
    }
    func removeOfferObserver(_ token: UUID) { offerObservers[token] = nil }
    func broadcastOffer() { offerObservers.values.forEach { $0.yield(currentOffer) } }

    func addActiveRideObserver(_ token: UUID, _ continuation: AsyncStream<Ride?>.Continuation) {
        activeRideObservers[token] = continuation
        continuation.yield(driverActiveRide())
    }
    func removeActiveRideObserver(_ token: UUID) { activeRideObservers[token] = nil }
    func broadcastActiveRide() {
        let ride = driverActiveRide()
        activeRideObservers.values.forEach { $0.yield(ride) }
    }

    func addMessageObserver(_ rideId: String, _ token: UUID, _ continuation: AsyncStream<[ChatMessage]>.Continuation) {
        messageObservers[rideId, default: [:]][token] = continuation
        continuation.yield(world.messages[rideId] ?? [])
    }
    func removeMessageObserver(_ rideId: String, _ token: UUID) { messageObservers[rideId]?[token] = nil }
    func broadcastMessages(_ rideId: String) {
        let list = world.messages[rideId] ?? []
        messageObservers[rideId]?.values.forEach { $0.yield(list) }
    }

    func addTypingObserver(_ rideId: String, _ token: UUID, _ continuation: AsyncStream<Bool>.Continuation) {
        typingObservers[rideId, default: [:]][token] = continuation
        continuation.yield(false)
    }
    func removeTypingObserver(_ rideId: String, _ token: UUID) { typingObservers[rideId]?[token] = nil }

    func addNotificationObserver(_ token: UUID, _ continuation: AsyncStream<[AppNotification]>.Continuation) {
        notificationObservers[token] = continuation
        continuation.yield(currentNotifications())
    }
    func removeNotificationObserver(_ token: UUID) { notificationObservers[token] = nil }

    func currentNotifications() -> [AppNotification] {
        guard let uid = world.currentUserId else { return [] }
        return (world.notifications[uid] ?? []).sorted { $0.createdAt > $1.createdAt }
    }

    func notify(_ userId: String, title: String, body: String) {
        world.notifications[userId, default: []].append(AppNotification(title: title, body: body, createdAt: now))
        if userId == world.currentUserId {
            let list = currentNotifications()
            notificationObservers.values.forEach { $0.yield(list) }
        }
    }

    // MARK: Queries

    func driverActiveRide() -> Ride? {
        world.rides.values
            .filter { $0.driver?.driverId == DemoFixtures.driverId && ($0.status.isActive || $0.status == .completed || $0.status == .paymentPending) }
            .sorted { $0.createdAt > $1.createdAt }
            .first
    }

    func visibleVehicles(category: RideCategory?, center: GeoPoint) -> [VehiclePosition] {
        fleet
            .filter { $0.busyRideId == nil && (category == nil || $0.category == category) && Geo.distanceMeters($0.position, center) < 5_000 }
            .prefix(12)
            .map { VehiclePosition(id: $0.id, coordinate: $0.position, heading: $0.heading, category: $0.category) }
    }

    func locationUpdate(for rideId: String) -> DriverLocationUpdate? {
        guard let sim = world.sim[rideId], let location = sim.driverLocation, let ride = world.rides[rideId] else { return nil }
        var remaining: Double?
        var eta: Int?
        switch ride.status {
        case .driverAssigned, .driverEnRoute:
            if let route = sim.approachRoute { remaining = route.totalMeters * (1 - sim.progress) }
        case .inProgress:
            remaining = sim.tripRoute.totalMeters * (1 - sim.progress)
        default: break
        }
        if let remaining { eta = DriverMatcher.etaSeconds(distanceMeters: remaining / 1.3, category: ride.category) }
        return DriverLocationUpdate(coordinate: location, heading: sim.driverHeading, etaSeconds: eta, remainingMeters: remaining, updatedAt: now)
    }
}

extension JSONEncoder {
    static let demo: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        return e
    }()
}

extension JSONDecoder {
    static let demo: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }()
}
