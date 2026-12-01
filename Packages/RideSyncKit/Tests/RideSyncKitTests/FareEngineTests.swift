import XCTest
@testable import RideSyncKit

final class FareEngineTests: XCTestCase {
    private let engine = FareEngine()

    private struct VectorFile: Decodable {
        struct Promo: Decodable { let type: String; let code: String; let basisPoints: Int64?; let maxDiscount: Int64?; let amount: Int64? }
        struct Expected: Decodable {
            let distanceCharge, timeCharge, surgeCharge, bookingFee, discount, minimumFareAdjustment, total: Int64
        }
        struct Vector: Decodable {
            let name: String; let category: String; let distanceMeters: Int; let durationSeconds: Int
            let surgeBasisPoints: Int64; let promo: Promo?; let expected: Expected
        }
        let vectors: [Vector]
    }

    func testSharedVectorsMatchBackendContract() throws {
        // Packages/RideSyncKit/Tests/RideSyncKitTests/<file> → repo root
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("shared/fare-test-vectors.json"))
        let file = try JSONDecoder().decode(VectorFile.self, from: data)
        XCTAssertGreaterThanOrEqual(file.vectors.count, 7)
        for v in file.vectors {
            let category = try XCTUnwrap(RideCategory(rawValue: v.category))
            var promo: Promotion?
            if let p = v.promo {
                promo = p.type == "percentage"
                    ? .percentage(code: p.code, basisPoints: p.basisPoints ?? 0, maxDiscount: .paise(p.maxDiscount ?? 0))
                    : .flat(code: p.code, amount: .paise(p.amount ?? 0))
            }
            let fare = try engine.estimate(category: category, distanceMeters: v.distanceMeters, durationSeconds: v.durationSeconds,
                                           surgeBasisPoints: v.surgeBasisPoints, promotion: promo)
            XCTAssertEqual(fare.distanceCharge.minorUnits, v.expected.distanceCharge, v.name)
            XCTAssertEqual(fare.timeCharge.minorUnits, v.expected.timeCharge, v.name)
            XCTAssertEqual(fare.surgeCharge.minorUnits, v.expected.surgeCharge, v.name)
            XCTAssertEqual(fare.bookingFee.minorUnits, v.expected.bookingFee, v.name)
            XCTAssertEqual(fare.discount.minorUnits, v.expected.discount, v.name)
            XCTAssertEqual(fare.minimumFareAdjustment.minorUnits, v.expected.minimumFareAdjustment, v.name)
            XCTAssertEqual(fare.total.minorUnits, v.expected.total, v.name)
        }
    }

    func testRejectsInvalidInput() {
        XCTAssertThrowsError(try engine.estimate(category: .mini, distanceMeters: -1, durationSeconds: 10)) { XCTAssertEqual($0 as? FareError, .invalidDistance) }
        XCTAssertThrowsError(try engine.estimate(category: .mini, distanceMeters: 10, durationSeconds: -5)) { XCTAssertEqual($0 as? FareError, .invalidDuration) }
        XCTAssertThrowsError(try engine.estimate(category: .mini, distanceMeters: 10, durationSeconds: 5, surgeBasisPoints: 9_000)) { XCTAssertEqual($0 as? FareError, .invalidSurge) }
        XCTAssertThrowsError(try engine.estimate(category: .mini, distanceMeters: 10, durationSeconds: 5, surgeBasisPoints: 40_000))
        XCTAssertThrowsError(try engine.estimate(category: .mini, distanceMeters: 400_000, durationSeconds: 5))
        XCTAssertThrowsError(try engine.estimate(category: .mini, distanceMeters: 10, durationSeconds: 5,
                                                 promotion: .percentage(code: "X", basisPoints: 20_000, maxDiscount: .rupees(10))))
    }

    func testTotalsAreWholeRupeesAndAtLeastMinimum() throws {
        for category in RideCategory.allCases {
            for distance in stride(from: 0, through: 30_000, by: 1_777) {
                let fare = try engine.estimate(category: category, distanceMeters: distance, durationSeconds: distance / 6)
                XCTAssertEqual(fare.total.minorUnits % 100, 0)
                XCTAssertGreaterThanOrEqual(fare.total, engine.policy(for: category).minimumFare)
            }
        }
    }

    func testFareIsMonotonicInDistance() throws {
        var previous = Money.zero
        for distance in stride(from: 0, through: 50_000, by: 2_500) {
            let fare = try engine.estimate(category: .auto, distanceMeters: distance, durationSeconds: 600)
            XCTAssertGreaterThanOrEqual(fare.total, previous)
            previous = fare.total
        }
    }

    func testCategoryOrderingForTypicalTrip() throws {
        let estimates = try engine.estimates(distanceMeters: 8_000, durationSeconds: 1_500)
        XCTAssertEqual(estimates.map(\.category), [.bike, .auto, .mini, .premium, .xl])
    }

    func testCancellationFeeRules() {
        XCTAssertEqual(engine.cancellationFee(category: .mini, status: .matching, secondsSinceAssignment: 0, cancelledBy: .passenger), .zero)
        XCTAssertEqual(engine.cancellationFee(category: .mini, status: .driverAssigned, secondsSinceAssignment: 60, cancelledBy: .passenger), .zero)
        XCTAssertEqual(engine.cancellationFee(category: .mini, status: .driverEnRoute, secondsSinceAssignment: 300, cancelledBy: .passenger), .rupees(40))
        XCTAssertEqual(engine.cancellationFee(category: .mini, status: .driverArrived, secondsSinceAssignment: 10, cancelledBy: .passenger), .rupees(40))
        XCTAssertEqual(engine.cancellationFee(category: .mini, status: .driverArrived, secondsSinceAssignment: 999, cancelledBy: .driver), .zero)
    }

    func testMoneyFormattingUsesIndianGrouping() {
        XCTAssertEqual(Money.rupees(170).formatted, "₹170")
        XCTAssertEqual(Money.paise(123_456_789).formatted, "₹12,34,567.89")
        XCTAssertEqual(Money.rupees(1_000).formatted, "₹1,000")
        XCTAssertEqual(Money.paise(-250).formatted, "-₹2.50")
        XCTAssertEqual(Money.roundedDivide(5, by: 10), 1)
        XCTAssertEqual(Money.roundedDivide(4, by: 10), 0)
        XCTAssertEqual(Money.paise(14_950).roundedToMajorUnit(), .rupees(150))
    }
}
