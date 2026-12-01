import XCTest
import RideSyncKit
#if canImport(RideSync)
@testable import RideSync
#else
@testable import AppCore
#endif

final class FirestoreMapperTests: XCTestCase {
    private let fare: [String: Any] = [
        "category": "MINI", "baseFare": 6000, "distanceCharge": 7500, "timeCharge": 3000, "surgeCharge": 0, "bookingFee": 500,
        "discount": 0, "minimumFareAdjustment": 0, "total": 17000, "surgeBasisPoints": 10000, "distanceMeters": 5000,
        "durationSeconds": 900, "promoCode": NSNull(), "currency": "INR"
    ]

    func testMapsBackendRideDocument() throws {
        let data: [String: Any] = [
            "passengerId": "p1", "passengerName": "Aarav", "driverId": "d1",
            "driver": ["name": "Priya", "rating": 4.8, "phoneMasked": "+91 99•••••233",
                       "vehicle": ["make": "Maruti", "model": "Dzire", "color": "White", "registrationNumber": "KA01AB4321", "category": "MINI"]],
            "participants": ["p1", "d1"], "category": "MINI",
            "pickup": ["name": "MG Road", "address": "Bengaluru", "lat": 12.9756, "lng": 77.605],
            "destination": ["name": "Koramangala", "address": "Bengaluru", "lat": 12.9352, "lng": 77.6245],
            "status": "DRIVER_EN_ROUTE", "estimatedFare": fare, "finalFare": NSNull(), "cancellationFee": NSNull(),
            "paymentMethod": "UPI", "paymentStatus": NSNull(), "idempotencyKey": "k", "assignedAtMs": 1_800_000_000_000,
            "createdAt": Date(timeIntervalSince1970: 1_800_000_000)
        ]
        let ride = try FirestoreMapper.ride(id: "r1", data: data)
        XCTAssertEqual(ride.status, .driverEnRoute)
        XCTAssertEqual(ride.driver?.vehicle.registrationNumber, "KA01AB4321")
        XCTAssertEqual(ride.estimatedFare.total, .rupees(170))
        XCTAssertNil(ride.finalFare)
        XCTAssertEqual(ride.assignedAt, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(ride.paymentMethod, .upi)
    }

    func testRejectsIncompleteDocuments() {
        XCTAssertThrowsError(try FirestoreMapper.ride(id: "x", data: ["passengerId": "p"]))
        XCTAssertThrowsError(try FirestoreMapper.ride(id: "x", data: ["passengerId": "p", "category": "MINI", "status": "BOGUS"]))
    }

    func testMapsOnlyPendingOffers() {
        var offer: [String: Any] = ["rideId": "r1", "status": "PENDING", "category": "AUTO", "pickup": ["name": "MG Road", "lat": 12.97, "lng": 77.6],
                                    "destinationName": "HSR", "distanceToPickupMeters": 800, "etaSeconds": 180, "estimatedFare": 24100,
                                    "tripDistanceMeters": 7300, "passengerFirstName": "Meera", "expiresAtMs": 1_800_000_020_000]
        XCTAssertEqual(FirestoreMapper.offer(data: offer)?.estimatedFare, .rupees(241))
        offer["status"] = "EXPIRED"
        XCTAssertNil(FirestoreMapper.offer(data: offer))
    }

    func testPlaceDictionaryTruncatesLongNames() {
        let place = Place(name: String(repeating: "a", count: 300), address: "x", coordinate: GeoPoint(latitude: 1, longitude: 2))
        XCTAssertEqual((FirestoreMapper.placeDictionary(place)["name"] as? String)?.count, 120)
    }
}
