import XCTest
@testable import RideSyncKit

final class EntityAndPresentationTests: XCTestCase {
    func testEveryStatusHasTitleProgressAndConsistentFlags() {
        for status in RideStatus.allCases {
            XCTAssertFalse(status.displayTitle.isEmpty)
            XCTAssertTrue((0...1).contains(status.progress))
            if status.isTerminal { XCTAssertFalse(status.isActive, "\(status)") }
            if status.allowsMessaging { XCTAssertTrue(status.isActive && status.hasAssignedDriver, "\(status)") }
        }
        // Progress is monotonic along the happy path.
        var status = RideStatus.requested
        while let next = RideStateMachine.happyPathSuccessor(of: status) {
            XCTAssertGreaterThanOrEqual(next.progress, status.progress)
            status = next
        }
        XCTAssertEqual(RideStateMachine.nextStates(from: .driverArrived, actor: .driver), [.cancelled, .inProgress])
        XCTAssertTrue(RideStateMachine.nextStates(from: .paid, actor: .admin).isEmpty)
        XCTAssertTrue(RideTransitionError.alreadyTerminal(.paid).description.contains("PAID"))
        XCTAssertTrue(RideTransitionError.invalidTransition(from: .matching, to: .paid).description.contains("MATCHING"))
        XCTAssertTrue(RideTransitionError.actorNotAllowed(actor: .passenger, from: .inProgress, to: .completed).description.contains("passenger"))
    }

    func testCategoryPresentation() {
        XCTAssertEqual(Set(RideCategory.allCases.map(\.displayName)).count, RideCategory.allCases.count)
        for category in RideCategory.allCases {
            XCTAssertTrue(category.displayName.hasPrefix("RideSync"))
            XCTAssertFalse(category.shortName.isEmpty)
            XCTAssertFalse(category.symbolName.isEmpty)
            XCTAssertGreaterThan(category.seats, 0)
            XCTAssertGreaterThan(category.averageSpeedKmh, 0)
            XCTAssertEqual(category.id, category.rawValue)
            let policy = FarePolicy.default(for: category)
            XCTAssertGreaterThanOrEqual(policy.minimumFare, policy.baseFare)
        }
        XCTAssertEqual(RideCategory.xl.seats, 6)
        XCTAssertEqual(RideCategory.bike.seats, 1)
    }

    func testRidePayableAmountAndApply() throws {
        let fare = try FareEngine().estimate(category: .auto, distanceMeters: 4_000, durationSeconds: 600)
        let place = Place(name: "A", address: "B", coordinate: GeoPoint(latitude: 12.9, longitude: 77.6))
        var ride = Ride(id: "r", passengerId: "p", passengerName: "Priya", category: .auto, pickup: place, destination: place,
                        status: .requested, estimatedFare: fare, paymentMethod: .wallet, idempotencyKey: "k", createdAt: Date())
        XCTAssertEqual(ride.payableAmount, fare.total)
        let t = Date(timeIntervalSince1970: 100)
        try ride.apply(.matching, actor: .system, at: t)
        try ride.apply(.driverAssigned, actor: .driver, at: t)
        try ride.apply(.driverEnRoute, actor: .driver, at: t)
        try ride.apply(.driverArrived, actor: .driver, at: t)
        try ride.apply(.inProgress, actor: .driver, at: t)
        try ride.apply(.completed, actor: .driver, at: t.addingTimeInterval(60))
        XCTAssertEqual(ride.startedAt, t)
        XCTAssertEqual(ride.completedAt, t.addingTimeInterval(60))
        ride.status = .cancelled
        ride.cancellationFee = .rupees(25)
        XCTAssertEqual(ride.payableAmount, .rupees(25))
        ride.cancellationFee = nil
        XCTAssertEqual(ride.payableAmount, .zero)
    }

    func testProfilesVehiclesAndMisc() {
        var user = UserProfile(id: "u", fullName: "Rohit Sampannavar", email: "r@x.com", role: .passenger)
        XCTAssertEqual(user.firstName, "Rohit")
        XCTAssertFalse(user.isProfileComplete)
        user.phone = "+919845012345"
        user.acceptedTermsAt = Date()
        XCTAssertTrue(user.isProfileComplete)

        let vehicle = Vehicle(id: "v", make: "Honda", model: "City", color: "Grey", registrationNumber: "KA01AB1234", category: .premium, year: 2023)
        XCTAssertEqual(vehicle.displayName, "Grey Honda City")
        let driver = DriverProfile(id: "d", fullName: "D", phone: "+91", licenseNumber: "L", verificationStatus: .pending, vehicle: vehicle)
        XCTAssertEqual(driver.completedTrips, 0)
        XCTAssertEqual(AssignedDriver(driverId: "d", name: "D", rating: 4.9, vehicle: vehicle, phoneMasked: "x").vehicle.year, 2023)

        XCTAssertTrue(DriverRating(rideId: "r", stars: 5).isValid)
        XCTAssertFalse(DriverRating(rideId: "r", stars: 0).isValid)
        XCTAssertFalse(DriverRating(rideId: "r", stars: 4, comment: String(repeating: "x", count: 501)).isValid)

        for method in PaymentMethod.allCases {
            XCTAssertFalse(method.displayName.isEmpty)
            XCTAssertFalse(method.symbolName.isEmpty)
            XCTAssertEqual(method.id, method.rawValue)
        }
        let saved = SavedPlace(kind: .home, place: Place(id: "p1", name: "Home", address: "", coordinate: GeoPoint(latitude: 1, longitude: 1)))
        XCTAssertEqual(saved.id, "p1")
        XCTAssertEqual(TrustedContact(name: "A", phone: "1").name, "A")
        XCTAssertFalse(AppNotification(title: "t", body: "b", createdAt: Date()).isRead)
        XCTAssertEqual(RideLifecycleEvent(status: .paid, actor: .system, at: Date()).status, .paid)
        let payment = Payment(id: "p", rideId: "r", amount: .rupees(1), method: .upi, status: .pending, idempotencyKey: "k", createdAt: Date())
        XCTAssertEqual(payment.status, .pending)
    }

    func testValidationMessagesAndLicence() {
        let all: [ValidationError] = [.emptyName, .invalidEmail, .weakPassword, .passwordMismatch, .invalidPhone, .termsNotAccepted,
                                      .invalidRegistrationNumber, .invalidLicense, .messageTooLong, .emptyMessage]
        XCTAssertEqual(Set(all.map(\.description)).count, all.count)
        XCTAssertNoThrow(try Validator.license("KA0120190012345"))
        XCTAssertThrowsError(try Validator.license("12345"))
        XCTAssertNoThrow(try Validator.name("Al"))
        XCTAssertThrowsError(try Validator.name(" A "))
        XCTAssertEqual(Validator.maskedPhone("123"), "•••")
    }

    func testOTPGenerationWithSystemRandom() {
        let otp = RideOTP.generate(issuedAt: Date())
        XCTAssertEqual(otp.code.count, 4)
        XCTAssertFalse(otp.isExpired(at: Date()))
    }

    func testMoneyArithmeticAndDescription() {
        XCTAssertEqual((Money.rupees(5) + .paise(50)).description, "₹5.50")
        XCTAssertEqual((Money.rupees(5) - .rupees(2)).minorUnits, 300)
        XCTAssertEqual(Money.rupees(100).multiplied(byBasisPoints: 15_000), .rupees(150))
        XCTAssertEqual(Money.roundedDivide(-15, by: 10), -2)
        XCTAssertEqual(Money(minorUnits: 100, currency: "USD").formatted, "USD 1")
    }
}
