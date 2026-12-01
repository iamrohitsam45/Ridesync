import CoreLocation
import MapKit
import RideSyncKit

extension GeoPoint {
    var clCoordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    init(_ coordinate: CLLocationCoordinate2D) { self.init(latitude: coordinate.latitude, longitude: coordinate.longitude) }
}

extension RoutePath {
    var clCoordinates: [CLLocationCoordinate2D] { points.map(\.clCoordinate) }

    /// Region that fits the whole route with padding.
    var boundingRegion: MKCoordinateRegion {
        let lats = points.map(\.latitude), lngs = points.map(\.longitude)
        let minLat = lats.min() ?? 0, maxLat = lats.max() ?? 0, minLng = lngs.min() ?? 0, maxLng = lngs.max() ?? 0
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLng + maxLng) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.01, (maxLat - minLat) * 1.6), longitudeDelta: max(0.01, (maxLng - minLng) * 1.6))
        return MKCoordinateRegion(center: center, span: span)
    }
}

extension MKCoordinateRegion {
    static func around(_ point: GeoPoint, meters: CLLocationDistance = 2_500) -> MKCoordinateRegion {
        MKCoordinateRegion(center: point.clCoordinate, latitudinalMeters: meters, longitudinalMeters: meters)
    }
}
