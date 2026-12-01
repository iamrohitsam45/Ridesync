import Foundation

/// Platform-independent coordinate (CoreLocation is not used in the domain layer).
public struct GeoPoint: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude) && !(latitude == 0 && longitude == 0)
    }
}

public enum Geo {
    public static let earthRadiusMeters = 6_371_008.8

    /// Great-circle distance in meters (Haversine).
    public static func distanceMeters(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLat = (b.latitude - a.latitude) * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadiusMeters * asin(min(1, sqrt(h)))
    }

    /// Initial bearing from a to b in degrees, 0…360 (0 = north).
    public static func bearingDegrees(from a: GeoPoint, to b: GeoPoint) -> Double {
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let degrees = atan2(y, x) * 180 / .pi
        return (degrees + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Linear interpolation (adequate for the short segments used in tracking).
    public static func interpolate(_ a: GeoPoint, _ b: GeoPoint, fraction: Double) -> GeoPoint {
        let t = min(max(fraction, 0), 1)
        return GeoPoint(latitude: a.latitude + (b.latitude - a.latitude) * t,
                        longitude: a.longitude + (b.longitude - a.longitude) * t)
    }

    /// Shortest angular interpolation for headings (avoids spinning 350° → 10° the long way).
    public static func interpolateHeading(_ from: Double, _ to: Double, fraction: Double) -> Double {
        var delta = (to - from).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        let value = from + delta * min(max(fraction, 0), 1)
        return (value + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Point at a given distance and bearing.
    public static func destination(from origin: GeoPoint, distanceMeters: Double, bearingDegrees: Double) -> GeoPoint {
        let delta = distanceMeters / earthRadiusMeters
        let theta = bearingDegrees * .pi / 180
        let lat1 = origin.latitude * .pi / 180, lon1 = origin.longitude * .pi / 180
        let lat2 = asin(sin(lat1) * cos(delta) + cos(lat1) * sin(delta) * cos(theta))
        let lon2 = lon1 + atan2(sin(theta) * sin(delta) * cos(lat1), cos(delta) - sin(lat1) * sin(lat2))
        return GeoPoint(latitude: lat2 * 180 / .pi, longitude: lon2 * 180 / .pi)
    }
}

/// Geohash encoding (base32), used for driver location indexing.
public enum Geohash {
    static let base32 = Array("0123456789bcdefghjkmnpqrstuvwxyz")

    public static func encode(_ point: GeoPoint, precision: Int = 9) -> String {
        var latRange = (-90.0, 90.0), lonRange = (-180.0, 180.0)
        var hash = "", bit = 0, ch = 0, even = true
        while hash.count < precision {
            if even {
                let mid = (lonRange.0 + lonRange.1) / 2
                if point.longitude >= mid { ch |= (1 << (4 - bit)); lonRange.0 = mid } else { lonRange.1 = mid }
            } else {
                let mid = (latRange.0 + latRange.1) / 2
                if point.latitude >= mid { ch |= (1 << (4 - bit)); latRange.0 = mid } else { latRange.1 = mid }
            }
            even.toggle()
            if bit < 4 { bit += 1 } else { hash.append(base32[ch]); bit = 0; ch = 0 }
        }
        return hash
    }

    /// Decodes to the cell centre.
    public static func decode(_ hash: String) -> GeoPoint? {
        var latRange = (-90.0, 90.0), lonRange = (-180.0, 180.0), even = true
        for c in hash.lowercased() {
            guard let index = base32.firstIndex(of: c) else { return nil }
            for i in stride(from: 4, through: 0, by: -1) {
                let bitSet = (index >> i) & 1 == 1
                if even {
                    let mid = (lonRange.0 + lonRange.1) / 2
                    if bitSet { lonRange.0 = mid } else { lonRange.1 = mid }
                } else {
                    let mid = (latRange.0 + latRange.1) / 2
                    if bitSet { latRange.0 = mid } else { latRange.1 = mid }
                }
                even.toggle()
            }
        }
        return GeoPoint(latitude: (latRange.0 + latRange.1) / 2, longitude: (lonRange.0 + lonRange.1) / 2)
    }
}

/// A polyline with cumulative distances for constant-speed interpolation.
public struct RoutePath: Codable, Hashable, Sendable {
    public let points: [GeoPoint]
    public let cumulativeMeters: [Double]
    /// True when generated by the simulator rather than MapKit; shown in UI.
    public let isSimulated: Bool

    public init(points: [GeoPoint], isSimulated: Bool = false) {
        precondition(!points.isEmpty, "RoutePath requires at least one point")
        self.points = points
        self.isSimulated = isSimulated
        var cumulative: [Double] = [0]
        for i in 1..<max(points.count, 1) where points.count > 1 {
            cumulative.append(cumulative[i - 1] + Geo.distanceMeters(points[i - 1], points[i]))
        }
        self.cumulativeMeters = cumulative
    }

    public var totalMeters: Double { cumulativeMeters.last ?? 0 }

    /// Position and heading after travelling `fraction` (0…1) of the route.
    public func position(atFraction fraction: Double) -> (point: GeoPoint, heading: Double) {
        guard points.count > 1, totalMeters > 0 else { return (points[0], 0) }
        let target = min(max(fraction, 0), 1) * totalMeters
        var index = 1
        while index < cumulativeMeters.count - 1 && cumulativeMeters[index] < target { index += 1 }
        let segStart = cumulativeMeters[index - 1], segEnd = cumulativeMeters[index]
        let segFraction = segEnd > segStart ? (target - segStart) / (segEnd - segStart) : 1
        let point = Geo.interpolate(points[index - 1], points[index], fraction: segFraction)
        return (point, Geo.bearingDegrees(from: points[index - 1], to: points[index]))
    }

    /// Deterministic "street-like" simulated route: an L-shaped Manhattan path with gentle jitter,
    /// used only when MapKit directions are unavailable. Always flagged `isSimulated`.
    public static func simulated(from start: GeoPoint, to end: GeoPoint, seed: UInt64 = 42) -> RoutePath {
        var rng = SeededGenerator(seed: seed)
        let corner = GeoPoint(latitude: start.latitude, longitude: end.longitude)
        var points: [GeoPoint] = [start]
        let steps = 6
        for leg in [(start, corner), (corner, end)] {
            for i in 1...steps {
                var p = Geo.interpolate(leg.0, leg.1, fraction: Double(i) / Double(steps))
                if i < steps {
                    p.latitude += Double.random(in: -0.0004...0.0004, using: &rng)
                    p.longitude += Double.random(in: -0.0004...0.0004, using: &rng)
                }
                points.append(p)
            }
        }
        return RoutePath(points: points, isSimulated: true)
    }
}

/// SplitMix64 — deterministic RNG for the simulation engine and tests.
public struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
