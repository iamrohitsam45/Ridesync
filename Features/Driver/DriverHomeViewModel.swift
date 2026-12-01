import CoreLocation
import Foundation
import MapKit
import Observation
import RideSyncKit

@MainActor
@Observable
final class DriverHomeViewModel {
    private(set) var profile: DriverProfile?
    private(set) var isOnline = false
    private(set) var offer: RideOffer?
    private(set) var activeRide: Ride?
    private(set) var ownLocation: DriverLocationUpdate?
    private(set) var displayRoute: PlannedRoute?
    private(set) var isLoadingProfile = true
    private(set) var isBusy = false
    private(set) var pinFeedback: String?
    private(set) var pinVerified = false
    var pinInput = ""
    var errorMessage: String?
    var showBackgroundLocationExplainer = false

    let user: UserProfile
    let isDemo: Bool
    let city: CityConfiguration
    private let drivers: DriverRepository
    private let rides: RideRepository
    private let location: LocationService
    private let routes: RouteService
    private let analytics: AnalyticsTracking
    private let notifications: NotificationService
    private var offerTask: Task<Void, Never>?
    private var rideTask: Task<Void, Never>?
    private var trackingTask: Task<Void, Never>?
    private var hasAskedForBackground = false

    init(user: UserProfile, container: DependencyContainer) {
        self.user = user
        self.isDemo = container.isDemo
        self.city = container.configuration.city
        self.drivers = container.drivers
        self.rides = container.rides
        self.location = container.location
        self.routes = container.routes
        self.analytics = container.analytics
        self.notifications = container.notifications
    }

    var phase: DriverPhase {
        if isLoadingProfile { return .offline }
        return DriverPhase.phase(profile: profile, online: isOnline, offer: offer, activeRide: activeRide)
    }

    /// Where to draw the driver: simulated position in Demo, otherwise validated GPS.
    var mapLocation: GeoPoint {
        if let ownLocation { return ownLocation.coordinate }
        return location.effectiveCoordinate
    }

    // MARK: Lifecycle

    func start() async {
        await loadProfile()
        observeOffers()
        observeActiveRide()
        location.requestWhenInUse()
    }

    func loadProfile() async {
        isLoadingProfile = true
        defer { isLoadingProfile = false }
        do { profile = try await drivers.driverProfile() } catch { errorMessage = AppError.from(error).errorDescription }
    }

    func profileUpdated(_ updated: DriverProfile) { profile = updated }

    private func observeOffers() {
        offerTask?.cancel()
        let stream = drivers.incomingOffers()
        offerTask = Task { [weak self] in
            for await offer in stream {
                guard let self else { return }
                if offer != nil && self.offer?.rideId != offer?.rideId {
                    Haptics.notify(.warning)
                    self.notifications.postLocal(title: "New ride request", body: offer.map { "\($0.pickupName) → \($0.destinationName)" } ?? "", identifier: "offer")
                }
                self.offer = offer
            }
        }
    }

    private func observeActiveRide() {
        rideTask?.cancel()
        let stream = drivers.observeActiveRide()
        rideTask = Task { [weak self] in
            for await ride in stream {
                guard let self else { return }
                await self.handle(ride)
            }
        }
    }

    private func handle(_ ride: Ride?) async {
        let previous = activeRide?.status
        activeRide = ride
        guard let ride else {
            trackingTask?.cancel()
            ownLocation = nil
            displayRoute = nil
            return
        }
        if previous != ride.status {
            pinFeedback = nil
            if ride.status != .driverArrived { pinInput = "" }
            if ride.status == .inProgress { pinVerified = true }
            if ride.status == .driverAssigned { pinVerified = false }
            await updateDisplayRoute(for: ride)
            if ride.status == .paid { Haptics.notify(.success) }
        }
        if trackingTask == nil { startTracking(rideId: ride.id) }
    }

    private func startTracking(rideId: String) {
        trackingTask?.cancel()
        let stream = rides.observeDriverLocation(rideId: rideId)
        trackingTask = Task { [weak self] in
            for await update in stream {
                guard let self else { return }
                if self.isDemo { self.ownLocation = update }
            }
        }
    }

    private func updateDisplayRoute(for ride: Ride) async {
        let from: GeoPoint, to: GeoPoint
        switch ride.status {
        case .driverAssigned, .driverEnRoute: from = mapLocation; to = ride.pickup.coordinate
        case .driverArrived, .inProgress: from = ride.pickup.coordinate; to = ride.destination.coordinate
        default: displayRoute = nil; return
        }
        displayRoute = try? await routes.route(from: from, to: to, allowSimulatedFallback: true)
    }

    // MARK: Availability

    func toggleOnline() async {
        isBusy = true
        defer { isBusy = false }
        let goingOnline = !isOnline
        do {
            if goingOnline {
                location.requestWhenInUse()
                let fix = await location.currentLocation(timeout: 4)
                let point = fix.map { GeoPoint($0.coordinate) }.flatMap { city.contains($0) ? $0 : nil } ?? (isDemo ? city.center : nil)
                try await drivers.setAvailability(online: true, location: point)
                isOnline = true
                beginLocationBroadcast(background: false)
            } else {
                try await drivers.setAvailability(online: false, location: nil)
                isOnline = false
                offer = nil
                if activeRide == nil { location.stopDriverTracking() }
            }
            Haptics.impact(.medium)
        } catch {
            errorMessage = AppError.from(error).errorDescription
        }
    }

    private func beginLocationBroadcast(background: Bool) {
        let drivers = self.drivers
        location.onTrackedLocation = { location in
            let point = GeoPoint(location.coordinate)
            Task {
                try? await drivers.publishLocation(point, heading: max(0, location.course), speed: max(0, location.speed),
                                                   accuracy: location.horizontalAccuracy)
            }
        }
        location.startDriverTracking(background: background)
    }

    // MARK: Offer

    func accept() async {
        guard let offer else { return }
        await perform {
            _ = try await self.drivers.accept(offer: offer)
            self.offer = nil
            self.analytics.track(.driverAssigned, [.category: offer.category.rawValue, .role: "driver"])
            Haptics.notify(.success)
        }
    }

    func reject() async {
        guard let offer else { return }
        self.offer = nil
        await perform { try await self.drivers.reject(offer: offer) }
    }

    // MARK: Trip actions

    func beginPickup() async {
        guard let ride = activeRide else { return }
        await perform { try await self.drivers.beginPickup(rideId: ride.id) }
    }

    func confirmArrival() async {
        guard let ride = activeRide else { return }
        await perform { try await self.drivers.confirmArrival(rideId: ride.id) }
    }

    func verifyPIN() async {
        guard let ride = activeRide else { return }
        let code = pinInput.filter(\.isNumber)
        guard code.count == RideOTP.digits else {
            pinFeedback = "Enter the 4-digit PIN from the passenger."
            return
        }
        await perform {
            let result = try await self.drivers.verifyOTP(rideId: ride.id, code: code)
            switch result {
            case .verified:
                self.pinVerified = true
                self.pinFeedback = "PIN verified"
                Haptics.notify(.success)
            case .incorrect(let remaining):
                self.pinFeedback = "Incorrect PIN. \(remaining) attempt\(remaining == 1 ? "" : "s") left."
                Haptics.notify(.error)
            case .locked:
                self.pinFeedback = "Too many attempts. Contact support to continue."
            case .expired:
                self.pinFeedback = "PIN expired. Ask the passenger to rebook."
            case .alreadyUsed:
                self.pinVerified = true
                self.pinFeedback = "PIN already verified"
            }
        }
    }

    /// Explains background location before asking (only needed for trips).
    func requestStartTrip() async {
        if !isDemo && !hasAskedForBackground && location.authorization == .authorizedWhenInUse {
            showBackgroundLocationExplainer = true
            return
        }
        await startTrip()
    }

    func allowBackgroundAndStart() async {
        hasAskedForBackground = true
        location.requestAlwaysForTrips()
        await startTrip()
    }

    func startTrip() async {
        guard let ride = activeRide else { return }
        hasAskedForBackground = true
        await perform {
            try await self.drivers.startRide(rideId: ride.id)
            self.beginLocationBroadcast(background: true)
            self.analytics.track(.rideStarted, [.role: "driver"])
        }
    }

    func completeTrip() async {
        guard let ride = activeRide else { return }
        await perform {
            _ = try await self.drivers.completeRide(rideId: ride.id)
            self.analytics.track(.rideCompleted, [.role: "driver", .category: ride.category.rawValue])
            if !self.isOnline { self.location.stopDriverTracking() } else { self.beginLocationBroadcast(background: false) }
        }
    }

    func confirmCash() async {
        guard let ride = activeRide else { return }
        await perform { try await self.drivers.confirmCashCollected(rideId: ride.id) }
    }

    func cancelTrip() async {
        guard let ride = activeRide else { return }
        await perform { try await self.drivers.cancelRide(rideId: ride.id, reason: "Driver cancelled") }
    }

    func dismissFinishedRide() {
        activeRide = nil
        trackingTask?.cancel()
        trackingTask = nil
        ownLocation = nil
        displayRoute = nil
    }

    func openNavigation() {
        guard let ride = activeRide else { return }
        let target = ride.status == .inProgress ? ride.destination : ride.pickup
        let item = MKMapItem(placemark: MKPlacemark(coordinate: target.coordinate.clCoordinate))
        item.name = target.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }

    private func perform(_ work: @escaping () async throws -> Void) async {
        isBusy = true
        defer { isBusy = false }
        do { try await work() } catch {
            errorMessage = AppError.from(error).errorDescription
            Haptics.notify(.error)
        }
    }
}
