import XCTest
@testable import RideSyncKit

final class GeoAndMatchingTests: XCTestCase {
    let mgRoad = GeoPoint(latitude: 12.9756, longitude: 77.6050)
    let koramangala = GeoPoint(latitude: 12.9352, longitude: 77.6245)
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testHaversineKnownDistance() {
        // MG Road → Koramangala is ~4.97 km straight-line.
        let d = Geo.distanceMeters(mgRoad, koramangala)
        XCTAssertEqual(d, 4_970, accuracy: 60)
        XCTAssertEqual(Geo.distanceMeters(mgRoad, mgRoad), 0, accuracy: 0.001)
        XCTAssertEqual(Geo.distanceMeters(mgRoad, koramangala), Geo.distanceMeters(koramangala, mgRoad), accuracy: 0.001)
    }

    func testBearingAndDestinationRoundTrip() {
        let p = Geo.destination(from: mgRoad, distanceMeters: 1_000, bearingDegrees: 90)
        XCTAssertEqual(Geo.distanceMeters(mgRoad, p), 1_000, accuracy: 1)
        XCTAssertEqual(Geo.bearingDegrees(from: mgRoad, to: p), 90, accuracy: 0.5)
    }

    func testHeadingInterpolationTakesShortestPath() {
        XCTAssertEqual(Geo.interpolateHeading(350, 10, fraction: 0.5), 0, accuracy: 0.001)
        XCTAssertEqual(Geo.interpolateHeading(10, 350, fraction: 0.5), 0, accuracy: 0.001)
        XCTAssertEqual(Geo.interpolateHeading(90, 180, fraction: 0.5), 135, accuracy: 0.001)
    }

    func testGeohashKnownValueAndRoundTrip() throws {
        XCTAssertEqual(Geohash.encode(GeoPoint(latitude: 57.64911, longitude: 10.40744), precision: 11), "u4pruydqqvj")
        let hash = Geohash.encode(mgRoad, precision: 9)
        XCTAssertTrue(hash.hasPrefix("tdr1"))
        let decoded = try XCTUnwrap(Geohash.decode(hash))
        XCTAssertLessThan(Geo.distanceMeters(decoded, mgRoad), 5)
        XCTAssertNil(Geohash.decode("ai!"))
    }

    func testRoutePathInterpolation() {
        let route = RoutePath(points: [mgRoad, koramangala])
        XCTAssertEqual(route.position(atFraction: 0).point, mgRoad)
        XCTAssertEqual(route.position(atFraction: 1).point.latitude, koramangala.latitude, accuracy: 1e-9)
        let mid = route.position(atFraction: 0.5).point
        XCTAssertEqual(Geo.distanceMeters(mid, mgRoad), route.totalMeters / 2, accuracy: 30)
    }

    func testSimulatedRouteIsDeterministicAndFlagged() {
        let a = RoutePath.simulated(from: mgRoad, to: koramangala, seed: 7)
        let b = RoutePath.simulated(from: mgRoad, to: koramangala, seed: 7)
        XCTAssertEqual(a, b)
        XCTAssertTrue(a.isSimulated)
        XCTAssertEqual(a.points.first, mgRoad)
        XCTAssertEqual(a.points.last, koramangala)
        XCTAssertGreaterThan(a.totalMeters, Geo.distanceMeters(mgRoad, koramangala))
    }

    private func driver(_ id: String, meters: Double, bearing: Double = 0, category: RideCategory = .mini, rating: Double = 4.8,
                        online: Bool = true, verified: Bool = true, available: Bool = true, age: TimeInterval = 5, accuracy: Double = 10) -> DriverCandidate {
        DriverCandidate(id: id, location: Geo.destination(from: mgRoad, distanceMeters: meters, bearingDegrees: bearing), category: category,
                        isOnline: online, isVerified: verified, isAvailable: available, lastUpdated: now.addingTimeInterval(-age),
                        rating: rating, gpsAccuracyMeters: accuracy)
    }

    func testMatcherFiltersIneligibleDrivers() {
        let drivers = [
            driver("ok", meters: 500),
            driver("offline", meters: 100, online: false),
            driver("unverified", meters: 100, verified: false),
            driver("busy", meters: 100, available: false),
            driver("wrongCategory", meters: 100, category: .auto),
            driver("stale", meters: 100, age: 600),
            driver("inaccurate", meters: 100, accuracy: 500),
            driver("far", meters: 9_000),
            driver("rejectedBefore", meters: 50)
        ]
        let ranked = DriverMatcher.rank(drivers, for: MatchRequest(pickup: mgRoad, category: .mini, now: now, excludedDriverIds: ["rejectedBefore"]))
        XCTAssertEqual(ranked.map(\.driver.id), ["ok"])
    }

    func testMatcherRanksByDistanceBucketThenRating() {
        let drivers = [
            driver("near-low", meters: 100, rating: 4.2),
            driver("near-high", meters: 200, rating: 4.9),   // same 250 m bucket → rating wins
            driver("mid", meters: 900, rating: 5.0),
            driver("near-tie", meters: 150, rating: 4.9)     // same bucket+rating → closer wins
        ]
        let ranked = DriverMatcher.rank(drivers, for: MatchRequest(pickup: mgRoad, category: .mini, now: now))
        XCTAssertEqual(ranked.map(\.driver.id), ["near-tie", "near-high", "near-low", "mid"])
    }

    func testMatcherLimitAndRadiusExpansion() {
        let drivers = (0..<10).map { driver("d\($0)", meters: Double(300 * ($0 + 1)), bearing: Double($0 * 36)) }
        XCTAssertEqual(DriverMatcher.rank(drivers, for: MatchRequest(pickup: mgRoad, category: .mini, now: now, limit: 3)).count, 3)
        XCTAssertEqual(DriverMatcher.radiusForAttempt(0), 3_000)
        XCTAssertEqual(DriverMatcher.radiusForAttempt(1), 4_500)
        XCTAssertEqual(DriverMatcher.radiusForAttempt(5), 8_000)
        XCTAssertEqual(DriverMatcher.etaSeconds(distanceMeters: 0, category: .bike), 60)
    }
}
