import CoreLocation
import MapKit
import Observation
import RideSyncKit

/// Route calculation with MKDirections, with an explicitly labelled simulated fallback.
struct RouteService: Sendable {
    var timeout: TimeInterval = 8

    func route(from origin: GeoPoint, to destination: GeoPoint, allowSimulatedFallback: Bool) async throws -> PlannedRoute {
        do {
            return try await withThrowingTaskGroup(of: PlannedRoute.self) { group in
                group.addTask { try await Self.mapKitRoute(from: origin, to: destination) }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    throw AppError.network
                }
                guard let first = try await group.next() else { throw AppError.network }
                group.cancelAll()
                return first
            }
        } catch {
            Log.ride.notice("MapKit route unavailable: \(error.localizedDescription, privacy: .public)")
            // Production must not silently invent routes; Demo may, and the UI labels it "Simulated route".
            guard allowSimulatedFallback else { throw AppError.network }
            return Self.simulatedRoute(from: origin, to: destination)
        }
    }

    static func simulatedRoute(from origin: GeoPoint, to destination: GeoPoint) -> PlannedRoute {
        let path = RoutePath.simulated(from: origin, to: destination, seed: UInt64(abs(Int(origin.latitude * 10_000) &+ Int(destination.longitude * 10_000))))
        let meters = Int(path.totalMeters)
        return PlannedRoute(path: path, distanceMeters: meters, durationSeconds: Int(Double(meters) / (22 / 3.6)))
    }

    private static func mapKitRoute(from origin: GeoPoint, to destination: GeoPoint) async throws -> PlannedRoute {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin.clCoordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination.clCoordinate))
        request.transportType = .automobile
        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.first else { throw AppError.notFound("No route found.") }
        let count = route.polyline.pointCount
        var coordinates = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: count)
        route.polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: count))
        let points = coordinates.map(GeoPoint.init)
        guard !points.isEmpty else { throw AppError.notFound("No route found.") }
        return PlannedRoute(path: RoutePath(points: points, isSimulated: false),
                            distanceMeters: Int(route.distance), durationSeconds: Int(route.expectedTravelTime))
    }
}

/// Destination autocomplete backed by MKLocalSearchCompleter.
@MainActor
@Observable
final class PlaceSearchModel: NSObject {
    private(set) var completions: [MKLocalSearchCompletion] = []
    private(set) var isSearching = false
    private(set) var errorMessage: String?
    private let completer = MKLocalSearchCompleter()
    private let region: MKCoordinateRegion

    init(city: CityConfiguration) {
        region = MKCoordinateRegion(center: city.center.clCoordinate,
                                    span: MKCoordinateSpan(latitudeDelta: city.spanDegrees * 2, longitudeDelta: city.spanDegrees * 2))
        super.init()
        completer.delegate = self
        completer.region = region
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func update(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.count < 2 {
            completions = []
            isSearching = false
            completer.cancel()
            return
        }
        isSearching = true
        completer.queryFragment = trimmed
    }

    func resolve(_ completion: MKLocalSearchCompletion) async throws -> Place {
        let request = MKLocalSearch.Request(completion: completion)
        request.region = region
        let response = try await MKLocalSearch(request: request).start()
        guard let item = response.mapItems.first else { throw AppError.notFound("Place not found.") }
        let coordinate = item.placemark.coordinate
        return Place(name: item.name ?? completion.title,
                     address: completion.subtitle.isEmpty ? (item.placemark.title ?? "") : completion.subtitle,
                     coordinate: GeoPoint(coordinate))
    }

    fileprivate func receive(_ results: [MKLocalSearchCompletion]) {
        completions = Array(results.prefix(8))
        isSearching = false
        errorMessage = nil
    }

    fileprivate func receive(error: Error) {
        isSearching = false
        errorMessage = "Search is unavailable right now."
    }
}

extension PlaceSearchModel: MKLocalSearchCompleterDelegate {
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = completer.results
        Task { @MainActor in self.receive(results) }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in self.receive(error: error) }
    }
}

/// Reverse/forward geocoding helpers.
enum Geocoding {
    static func reverse(_ point: GeoPoint) async -> Place {
        let fallback = Place(name: "Pinned location", address: String(format: "%.5f, %.5f", point.latitude, point.longitude), coordinate: point)
        guard let placemark = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: point.latitude, longitude: point.longitude)).first else {
            return fallback
        }
        let name = placemark.name ?? placemark.thoroughfare ?? fallback.name
        let address = [placemark.subLocality, placemark.locality].compactMap { $0 }.joined(separator: ", ")
        return Place(name: name, address: address.isEmpty ? fallback.address : address, coordinate: point)
    }

    static func forward(_ address: String) async throws -> GeoPoint {
        guard let location = try await CLGeocoder().geocodeAddressString(address).first?.location else {
            throw AppError.notFound("Address not found.")
        }
        return GeoPoint(location.coordinate)
    }
}
