import MapKit
import SwiftUI
import RideSyncKit

/// Rotating vehicle marker. Position changes are animated by the caller (smooth interpolation between updates).
struct VehicleMarker: View {
    let category: RideCategory
    let heading: Double
    var highlighted = false

    var body: some View {
        ZStack {
            Circle()
                .fill(highlighted ? RS.Colors.primary : RS.Colors.surface)
                .frame(width: highlighted ? 40 : 30, height: highlighted ? 40 : 30)
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            Image(systemName: category == .bike ? "scooter" : category == .auto ? "car.side.fill" : "car.top.radiowaves.rear.fill")
                .font(.system(size: highlighted ? 18 : 13, weight: .bold))
                .foregroundStyle(highlighted ? .white : RS.Colors.textPrimary)
                .rotationEffect(.degrees(heading))
        }
        .animation(RS.Motion.marker, value: heading)
        .accessibilityLabel(highlighted ? "Your driver" : "\(category.shortName) nearby")
    }
}

struct PlacePin: View {
    let systemImage: String
    let color: Color

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(color, in: Circle())
                .overlay(Circle().strokeBorder(.white, lineWidth: 2))
            Triangle().fill(color).frame(width: 10, height: 7)
        }
        .shadow(color: .black.opacity(0.2), radius: 3, y: 2)
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Reusable ride map: route polyline, pickup/destination pins, nearby vehicles and the assigned driver.
struct RideMapView: View {
    @Binding var camera: MapCameraPosition
    var vehicles: [VehiclePosition] = []
    var route: RoutePath?
    var pickup: Place?
    var destination: Place?
    var driver: (location: GeoPoint, heading: Double, category: RideCategory)?
    var showsUserLocation = true

    var body: some View {
        Map(position: $camera) {
            if showsUserLocation { UserAnnotation() }
            ForEach(vehicles) { vehicle in
                Annotation("", coordinate: vehicle.coordinate.clCoordinate, anchor: .center) {
                    VehicleMarker(category: vehicle.category, heading: vehicle.heading)
                }
                .annotationTitles(.hidden)
            }
            if let route {
                MapPolyline(coordinates: route.clCoordinates)
                    .stroke(route.isSimulated ? RS.Colors.secondary : RS.Colors.primary,
                            style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: route.isSimulated ? [8, 6] : []))
            }
            if let pickup {
                Annotation("Pickup", coordinate: pickup.coordinate.clCoordinate, anchor: .bottom) {
                    PlacePin(systemImage: "figure.wave", color: RS.Colors.success)
                }
                .annotationTitles(.hidden)
            }
            if let destination {
                Annotation("Destination", coordinate: destination.coordinate.clCoordinate, anchor: .bottom) {
                    PlacePin(systemImage: "flag.checkered", color: RS.Colors.error)
                }
                .annotationTitles(.hidden)
            }
            if let driver {
                Annotation("Driver", coordinate: driver.location.clCoordinate, anchor: .center) {
                    VehicleMarker(category: driver.category, heading: driver.heading, highlighted: true)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
    }
}
