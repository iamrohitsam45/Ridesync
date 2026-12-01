import Foundation

/// A driver as seen by the dispatcher.
public struct DriverCandidate: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public var location: GeoPoint
    public var category: RideCategory
    public var isOnline: Bool
    public var isVerified: Bool
    public var isAvailable: Bool
    public var lastUpdated: Date
    public var rating: Double
    public var gpsAccuracyMeters: Double

    public init(id: String, location: GeoPoint, category: RideCategory, isOnline: Bool = true, isVerified: Bool = true,
                isAvailable: Bool = true, lastUpdated: Date, rating: Double = 4.8, gpsAccuracyMeters: Double = 10) {
        self.id = id
        self.location = location
        self.category = category
        self.isOnline = isOnline
        self.isVerified = isVerified
        self.isAvailable = isAvailable
        self.lastUpdated = lastUpdated
        self.rating = rating
        self.gpsAccuracyMeters = gpsAccuracyMeters
    }
}

public struct MatchRequest: Sendable {
    public var pickup: GeoPoint
    public var category: RideCategory
    public var now: Date
    public var radiusMeters: Double
    public var maxLocationAge: TimeInterval
    public var maxGpsAccuracyMeters: Double
    public var excludedDriverIds: Set<String>
    public var limit: Int

    public init(pickup: GeoPoint, category: RideCategory, now: Date, radiusMeters: Double = 3_000, maxLocationAge: TimeInterval = 60,
                maxGpsAccuracyMeters: Double = 100, excludedDriverIds: Set<String> = [], limit: Int = 5) {
        self.pickup = pickup
        self.category = category
        self.now = now
        self.radiusMeters = radiusMeters
        self.maxLocationAge = maxLocationAge
        self.maxGpsAccuracyMeters = maxGpsAccuracyMeters
        self.excludedDriverIds = excludedDriverIds
        self.limit = limit
    }
}

public struct RankedDriver: Hashable, Sendable {
    public let driver: DriverCandidate
    public let distanceMeters: Double
    public let etaSeconds: Int
}

/// Ranking: eligibility filter → distance (in 250 m buckets) → rating → exact distance → id (stable).
/// Mirrored in backend/functions/src/matching/matcher.ts.
public enum DriverMatcher {
    public static let distanceBucketMeters = 250.0

    public static func rank(_ candidates: [DriverCandidate], for request: MatchRequest) -> [RankedDriver] {
        candidates
            .filter { isEligible($0, for: request) }
            .map { driver -> RankedDriver in
                let distance = Geo.distanceMeters(driver.location, request.pickup)
                return RankedDriver(driver: driver, distanceMeters: distance, etaSeconds: etaSeconds(distanceMeters: distance, category: driver.category))
            }
            .filter { $0.distanceMeters <= request.radiusMeters }
            .sorted(by: ranksBefore)
            .prefix(max(0, request.limit))
            .map { $0 }
    }

    public static func isEligible(_ driver: DriverCandidate, for request: MatchRequest) -> Bool {
        driver.isOnline && driver.isVerified && driver.isAvailable
            && driver.category == request.category
            && !request.excludedDriverIds.contains(driver.id)
            && request.now.timeIntervalSince(driver.lastUpdated) <= request.maxLocationAge
            && driver.gpsAccuracyMeters <= request.maxGpsAccuracyMeters
            && driver.location.isValid
    }

    static func ranksBefore(_ a: RankedDriver, _ b: RankedDriver) -> Bool {
        let bucketA = Int(a.distanceMeters / distanceBucketMeters), bucketB = Int(b.distanceMeters / distanceBucketMeters)
        if bucketA != bucketB { return bucketA < bucketB }
        if a.driver.rating != b.driver.rating { return a.driver.rating > b.driver.rating }
        if a.distanceMeters != b.distanceMeters { return a.distanceMeters < b.distanceMeters }
        return a.driver.id < b.driver.id
    }

    /// Road-distance ETA approximation: straight-line × 1.3 detour factor at category speed, min 60 s.
    public static func etaSeconds(distanceMeters: Double, category: RideCategory) -> Int {
        let speedMps = category.averageSpeedKmh * 1000 / 3600
        return max(60, Int((distanceMeters * 1.3 / speedMps).rounded()))
    }

    /// Radius expansion schedule used on retries.
    public static func radiusForAttempt(_ attempt: Int, initial: Double = 3_000, maximum: Double = 8_000) -> Double {
        min(maximum, initial * pow(1.5, Double(max(0, attempt))))
    }
}
