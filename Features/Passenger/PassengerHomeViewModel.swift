import Foundation
import Observation
import RideSyncKit

/// Orchestrates the passenger booking flow. All ride state comes from the backend (Demo or Firebase);
/// the UI never shows a booking, cancellation or payment as successful before the backend confirms it.
@MainActor
@Observable
final class PassengerHomeViewModel {
    // MARK: Published state
    private(set) var phase: PassengerBookingPhase = .idle
    private(set) var pickup: Place?
    private(set) var destination: Place?
    private(set) var route: PlannedRoute?
    private(set) var quote: FareQuote?
    var selectedCategory: RideCategory = .mini
    var paymentMethod: PaymentMethod = .upi
    var promoInput = ""
    private(set) var vehicles: [VehiclePosition] = []
    private(set) var ride: Ride?
    private(set) var driverLocation: DriverLocationUpdate?
    private(set) var otp: String?
    private(set) var isLoadingQuote = false
    private(set) var isBusy = false
    private(set) var paymentOutcome: PaymentOutcome?
    private(set) var savedPlaces: [SavedPlace] = []
    private(set) var recents: [Place] = []
    private(set) var lastCancellationFee: Money?
    var errorMessage: String?
    var infoMessage: String?

    /// Idempotency keys: one per booking attempt and per payment attempt, reused on retries.
    private(set) var bookingKey = UUID().uuidString
    private var paymentKey = UUID().uuidString

    // MARK: Dependencies
    let user: UserProfile
    private let rides: RideRepository
    private let payments: PaymentRepository
    private let accountData: AccountDataRepository
    private let routes: RouteService
    private let location: LocationService
    private let cache: LocalCache
    private let analytics: AnalyticsTracking
    private let liveActivities: LiveActivityService
    private let notifications: NotificationService
    private let allowSimulatedRoutes: Bool
    let city: CityConfiguration

    private var vehicleTask: Task<Void, Never>?
    private var rideTask: Task<Void, Never>?
    private var trackingTask: Task<Void, Never>?
    private var started = false

    init(user: UserProfile, container: DependencyContainer) {
        self.user = user
        self.rides = container.rides
        self.payments = container.payments
        self.accountData = container.accountData
        self.routes = container.routes
        self.location = container.location
        self.cache = container.cache
        self.analytics = container.analytics
        self.liveActivities = container.liveActivities
        self.notifications = container.notifications
        self.allowSimulatedRoutes = container.isDemo
        self.city = container.configuration.city
    }

    var selectedFare: FareBreakdown? { quote?.estimates.first { $0.category == selectedCategory } }
    var popularPlaces: [Place] { city.popularPlaces }

    // MARK: Lifecycle

    func start() async {
        guard !started else { return }
        started = true
        recents = cache.recents(ownerId: user.id)
        savedPlaces = (try? await accountData.savedPlaces()) ?? []
        await refreshPickup()
        startVehicleStream()
        await restoreActiveRide()
        await notifications.requestAuthorization()
    }

    func stop() {
        vehicleTask?.cancel()
        rideTask?.cancel()
        trackingTask?.cancel()
        started = false
    }

    func refreshPickup() async {
        _ = await location.currentLocation(timeout: 3)
        let point = location.effectiveCoordinate
        var place = await Geocoding.reverse(point)
        if location.isUsingFallbackLocation {
            place = Place(id: "fallback-pickup", name: "\(city.name) centre (demo location)", address: "Your GPS location is outside \(city.name)", coordinate: point)
        }
        pickup = place
    }

    func setPickup(_ place: Place) {
        pickup = place
        startVehicleStream()
        if destination != nil { Task { await planRoute() } }
    }

    private func startVehicleStream() {
        vehicleTask?.cancel()
        let center = pickup?.coordinate ?? city.center
        let stream = rides.nearbyVehicles(around: center, category: nil)
        vehicleTask = Task { [weak self] in
            for await list in stream {
                guard let self, !Task.isCancelled else { return }
                self.vehicles = list
            }
        }
    }

    /// Restores an in-flight ride after relaunch (application relaunch recovery).
    func restoreActiveRide() async {
        guard ride == nil else { return }
        do {
            if let active = try await rides.activeRide() {
                pickup = active.pickup
                destination = active.destination
                selectedCategory = active.category
                attach(to: active)
            }
        } catch {
            Log.ride.error("Active ride restore failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Destination & quote

    func selectDestination(_ place: Place) async {
        destination = place
        cache.addRecent(place, ownerId: user.id)
        recents = cache.recents(ownerId: user.id)
        analytics.track(.destinationSelected)
        await planRoute()
    }

    func planRoute() async {
        guard let pickup, let destination else { return }
        guard Geo.distanceMeters(pickup.coordinate, destination.coordinate) >= 100 else {
            errorMessage = "Pickup and destination are too close."
            return
        }
        isLoadingQuote = true
        defer { isLoadingQuote = false }
        do {
            let planned = try await PerformanceTrace.measure("route_rendering") {
                try await routes.route(from: pickup.coordinate, to: destination.coordinate, allowSimulatedFallback: allowSimulatedRoutes)
            }
            route = planned
            bookingKey = UUID().uuidString
            phase = .choosingRide
            await refreshQuote()
        } catch {
            errorMessage = AppError.from(error).errorDescription
        }
    }

    func refreshQuote() async {
        guard let pickup, let destination, let route else { return }
        isLoadingQuote = true
        defer { isLoadingQuote = false }
        do {
            let promo = promoInput.trimmingCharacters(in: .whitespaces).isEmpty ? nil : promoInput.uppercased()
            quote = try await rides.estimateFares(pickup: pickup, destination: destination, route: route, promoCode: promo)
            analytics.track(.fareEstimated, [.simulated: route.isSimulated ? "true" : "false"])
        } catch {
            errorMessage = AppError.from(error).errorDescription
        }
    }

    func applyPromo() async {
        let code = promoInput.trimmingCharacters(in: .whitespaces)
        guard !code.isEmpty else { return }
        do {
            _ = try await rides.validatePromo(code: code)
            infoMessage = "Promo \(code.uppercased()) applied."
            await refreshQuote()
        } catch {
            promoInput = ""
            errorMessage = AppError.from(error).errorDescription
        }
    }

    func clearDestination() {
        destination = nil
        route = nil
        quote = nil
        promoInput = ""
        phase = .idle
    }

    // MARK: Booking

    func requestRide() async {
        guard let pickup, let destination, let route, phase == .choosingRide else { return }
        phase = .requesting
        isBusy = true
        defer { isBusy = false }
        let promo = quote?.promoCode
        let draft = RideRequestDraft(pickup: pickup, destination: destination, category: selectedCategory, paymentMethod: paymentMethod,
                                     route: route, promoCode: promo, idempotencyKey: bookingKey)
        do {
            let created = try await PerformanceTrace.measure("ride_request") {
                try await BookRideUseCase(rides: rides).execute(draft)
            }
            analytics.track(.rideRequested, [.category: selectedCategory.rawValue, .paymentMethod: paymentMethod.rawValue])
            Haptics.notify(.success)
            attach(to: created)
        } catch {
            // The booking was not confirmed: return to the options sheet. The same key is reused on retry.
            phase = .choosingRide
            errorMessage = AppError.from(error).errorDescription
            Haptics.notify(.error)
        }
    }

    private func attach(to newRide: Ride) {
        ride = newRide
        phase = PassengerBookingPhase.phase(for: newRide)
        observeRide(id: newRide.id)
    }

    private func observeRide(id: String) {
        rideTask?.cancel()
        let stream = rides.observeRide(id: id)
        rideTask = Task { [weak self] in
            do {
                for try await update in stream {
                    guard let self, !Task.isCancelled else { return }
                    await self.handle(update)
                }
            } catch {
                self?.errorMessage = AppError.from(error).errorDescription
            }
        }
    }

    private func handle(_ update: Ride) async {
        let previous = ride?.status
        ride = update
        if previous != update.status {
            await onStatusChange(from: previous, to: update)
        }
        liveActivities.sync(ride: update, etaSeconds: driverLocation?.etaSeconds, pin: otp)
    }

    private func onStatusChange(from previous: RideStatus?, to update: Ride) async {
        Log.ride.info("Ride status \(update.status.rawValue, privacy: .public)")
        let newPhase = PassengerBookingPhase.phase(for: update)
        switch update.status {
        case .driverAssigned:
            Haptics.notify(.success)
            analytics.track(.driverAssigned, [.category: update.category.rawValue])
            notifications.postLocal(title: "Driver assigned", body: "\(update.driver?.name ?? "Your driver") is on the way.", identifier: update.id)
        case .driverArrived:
            Haptics.impact(.heavy)
            notifications.postLocal(title: "Your driver has arrived", body: "Share your ride PIN to start.", identifier: update.id)
        case .inProgress:
            analytics.track(.rideStarted)
        case .paymentPending:
            analytics.track(.rideCompleted, [.category: update.category.rawValue])
            paymentKey = UUID().uuidString
            paymentMethod = update.paymentMethod
        case .matchFailed, .expired:
            Haptics.notify(.warning)
            errorMessage = update.status == .matchFailed ? "No drivers are available right now. Please try again." : "Your request expired. Please try again."
            trackingTask?.cancel()
            ride = nil
            bookingKey = UUID().uuidString
            phase = route == nil ? .idle : .choosingRide
            return
        case .cancelled:
            analytics.track(.rideCancelled)
            trackingTask?.cancel()
            if newPhase == .idle {
                infoMessage = "Ride cancelled."
                resetAfterRide()
                return
            }
            paymentKey = UUID().uuidString
        default:
            break
        }
        if update.status.hasAssignedDriver && update.status.isActive {
            if otp == nil { otp = try? await rides.rideOTP(rideId: update.id) }
            if trackingTask == nil || trackingTask?.isCancelled == true { startTracking(rideId: update.id) }
        }
        if !update.status.isActive { trackingTask?.cancel() }
        phase = newPhase
        if newPhase == .idle { resetAfterRide() }
    }

    private func startTracking(rideId: String) {
        trackingTask?.cancel()
        let stream = rides.observeDriverLocation(rideId: rideId)
        trackingTask = Task { [weak self] in
            for await update in stream {
                guard let self, !Task.isCancelled else { return }
                self.driverLocation = update
            }
        }
    }

    // MARK: In-ride actions

    func cancelRide(reason: String?) async {
        guard let ride else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let fee = try await rides.cancelRide(id: ride.id, reason: reason)
            lastCancellationFee = fee
            // State is updated via the ride listener once the backend confirms the cancellation.
        } catch {
            errorMessage = AppError.from(error).errorDescription
        }
    }

    /// Estimated cancellation fee shown in the confirmation dialog (server decides the actual fee).
    var estimatedCancellationFee: Money {
        guard let ride else { return .zero }
        let seconds = Int(Date().timeIntervalSince(ride.assignedAt ?? Date()))
        return FareEngine().cancellationFee(category: ride.category, status: ride.status, secondsSinceAssignment: seconds, cancelledBy: .passenger)
    }

    // MARK: Payment & rating

    func pay() async {
        guard let ride else { return }
        isBusy = true
        defer { isBusy = false }
        paymentOutcome = nil
        do {
            let outcome = try await PayForRideUseCase(payments: payments).execute(rideId: ride.id, method: paymentMethod, idempotencyKey: paymentKey)
            paymentOutcome = outcome
            switch outcome {
            case .succeeded:
                analytics.track(.paymentCompleted, [.paymentMethod: paymentMethod.rawValue])
                Haptics.notify(.success)
            case .failed:
                paymentKey = UUID().uuidString // next attempt is a new payment intent
                Haptics.notify(.error)
            case .awaitingCashConfirmation:
                break
            }
        } catch {
            errorMessage = AppError.from(error).errorDescription
        }
    }

    func submitRating(stars: Int, tags: [String], comment: String) async {
        guard let ride else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await rides.rateDriver(DriverRating(rideId: ride.id, stars: stars, tags: tags, comment: comment.isEmpty ? nil : comment))
            analytics.track(.ratingSubmitted, [.stars: String(stars)])
            infoMessage = "Thanks for your feedback!"
            resetAfterRide()
        } catch {
            errorMessage = AppError.from(error).errorDescription
        }
    }

    func skipRating() { resetAfterRide() }

    func receiptURL() async -> URL? {
        guard let ride else { return nil }
        do {
            return try ReceiptPDFRenderer.render(try await payments.receipt(rideId: ride.id))
        } catch {
            errorMessage = AppError.from(error).errorDescription
            return nil
        }
    }

    private func resetAfterRide() {
        if let ride { cache.cache(rides: [ride], ownerId: user.id) }
        liveActivities.end(ride: ride)
        rideTask?.cancel()
        trackingTask?.cancel()
        ride = nil
        otp = nil
        driverLocation = nil
        paymentOutcome = nil
        destination = nil
        route = nil
        quote = nil
        promoInput = ""
        bookingKey = UUID().uuidString
        phase = .idle
    }

    /// Text used by the share-trip sheet (no precise coordinates of the passenger are included).
    var shareTripText: String {
        guard let ride else { return "" }
        let driver = ride.driver.map { "\($0.name) · \($0.vehicle.displayName) · \($0.vehicle.registrationNumber)" } ?? "Driver being assigned"
        return "I'm on a RideSync trip from \(ride.pickup.name) to \(ride.destination.name).\nDriver: \(driver)\nStatus: \(ride.status.displayTitle)"
    }
}
