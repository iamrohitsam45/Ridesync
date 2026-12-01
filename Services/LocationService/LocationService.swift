import CoreLocation
import Observation
import RideSyncKit

/// CoreLocation wrapper: permissions, accuracy validation, throttling and battery-aware driver tracking.
@MainActor
@Observable
final class LocationService: NSObject {
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private(set) var isPreciseLocation = true
    private(set) var lastLocation: CLLocation?
    private(set) var isTrackingTrip = false
    private(set) var lastError: String?

    /// Called with validated, throttled locations while driver tracking is active.
    @ObservationIgnored var onTrackedLocation: ((CLLocation) -> Void)?

    private let manager = CLLocationManager()
    @ObservationIgnored private var lastDelivered: CLLocation?
    let city: CityConfiguration

    /// Throttle: deliver at most every 3 s unless moved 25 m.
    @ObservationIgnored var minimumInterval: TimeInterval = 3
    @ObservationIgnored var minimumDistance: CLLocationDistance = 25
    static let maxAcceptableAccuracy: CLLocationAccuracy = 100
    static let maxLocationAge: TimeInterval = 30

    init(city: CityConfiguration) {
        self.city = city
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 10
        authorization = manager.authorizationStatus
        isPreciseLocation = manager.accuracyAuthorization == .fullAccuracy
    }

    var isAuthorized: Bool { authorization == .authorizedWhenInUse || authorization == .authorizedAlways }
    var isDenied: Bool { authorization == .denied || authorization == .restricted }

    /// The best pickup coordinate: real GPS when inside the supported city, otherwise the city centre (demo).
    var effectiveCoordinate: GeoPoint {
        if let location = lastLocation, Self.isUsable(location) {
            let point = GeoPoint(location.coordinate)
            if city.contains(point) { return point }
        }
        return city.center
    }

    var isUsingFallbackLocation: Bool {
        guard let location = lastLocation, Self.isUsable(location) else { return true }
        return !city.contains(GeoPoint(location.coordinate))
    }

    func requestWhenInUse() {
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.requestLocation()
    }

    /// Only requested when a driver starts a trip; explained in the UI first.
    func requestAlwaysForTrips() {
        if authorization == .authorizedWhenInUse { manager.requestAlwaysAuthorization() }
    }

    func startForegroundUpdates() {
        guard isAuthorized else { return }
        manager.startUpdatingLocation()
    }

    func stopForegroundUpdates() {
        guard !isTrackingTrip else { return }
        manager.stopUpdatingLocation()
    }

    /// Battery-aware continuous tracking for an online driver / active trip.
    func startDriverTracking(background: Bool) {
        isTrackingTrip = true
        manager.activityType = .automotiveNavigation
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 15
        manager.pausesLocationUpdatesAutomatically = false
        if background && authorization == .authorizedAlways {
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
        }
        manager.startUpdatingLocation()
        manager.startUpdatingHeading()
    }

    /// Stops continuous tracking when the driver goes offline or the trip ends.
    func stopDriverTracking() {
        isTrackingTrip = false
        manager.allowsBackgroundLocationUpdates = false
        manager.stopUpdatingHeading()
        manager.stopUpdatingLocation()
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    /// One-shot fix with timeout; returns nil if no acceptable fix arrives in time.
    func currentLocation(timeout: TimeInterval = 6) async -> CLLocation? {
        if let location = lastLocation, Self.isUsable(location) { return location }
        guard isAuthorized else { return nil }
        manager.requestLocation()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let location = lastLocation, Self.isUsable(location) { return location }
        }
        lastError = "Couldn't get a precise location. Using \(city.name) centre."
        return nil
    }

    nonisolated static func isUsable(_ location: CLLocation) -> Bool {
        location.horizontalAccuracy >= 0
            && location.horizontalAccuracy <= maxAcceptableAccuracy
            && abs(location.timestamp.timeIntervalSinceNow) <= maxLocationAge
    }

    fileprivate func handle(_ locations: [CLLocation]) {
        guard let latest = locations.last(where: Self.isUsable) else { return }
        lastLocation = latest
        guard isTrackingTrip else { return }
        if let previous = lastDelivered,
           latest.timestamp.timeIntervalSince(previous.timestamp) < minimumInterval,
           latest.distance(from: previous) < minimumDistance {
            return
        }
        lastDelivered = latest
        onTrackedLocation?(latest)
    }

    fileprivate func handleAuthorizationChange() {
        authorization = manager.authorizationStatus
        isPreciseLocation = manager.accuracyAuthorization == .fullAccuracy
        if isAuthorized { manager.requestLocation() }
        if !isAuthorized && isTrackingTrip { stopDriverTracking() }
    }

    fileprivate func handle(error: Error) {
        if (error as? CLError)?.code == .locationUnknown { return }
        lastError = error.localizedDescription
    }
}

extension LocationService: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in self.handle(locations) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.handleAuthorizationChange() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.handle(error: error) }
    }
}
