import XCTest
@testable import RideSyncKit

final class RideStateMachineTests: XCTestCase {
    func testHappyPathIsFullyAllowed() throws {
        let path: [(RideStatus, RideActor)] = [
            (.matching, .system), (.driverAssigned, .driver), (.driverEnRoute, .driver), (.driverArrived, .driver),
            (.inProgress, .driver), (.completed, .driver), (.paymentPending, .system), (.paid, .system)
        ]
        var status = RideStatus.requested
        for (next, actor) in path { status = try RideStateMachine.transition(from: status, to: next, actor: actor) }
        XCTAssertEqual(status, .paid)
        XCTAssertTrue(status.isTerminal)
    }

    /// Exhaustive: every (from, to, actor) triple must match the table exactly.
    func testExhaustiveTransitionMatrix() {
        var allowedCount = 0
        for from in RideStatus.allCases {
            for to in RideStatus.allCases {
                for actor in RideActor.allCases {
                    let expected = RideStateMachine.transitions[from]?[to]?.contains(actor) ?? false
                    let result = Result { try RideStateMachine.transition(from: from, to: to, actor: actor) }
                    switch result {
                    case .success(let s):
                        XCTAssertTrue(expected, "\(from)->\(to) by \(actor) should be rejected")
                        XCTAssertEqual(s, to)
                        allowedCount += 1
                    case .failure:
                        XCTAssertFalse(expected, "\(from)->\(to) by \(actor) should be allowed")
                    }
                }
            }
        }
        XCTAssertEqual(allowedCount, 32)
    }

    func testTerminalStatesRejectEverything() {
        for terminal in RideStatus.allCases where terminal.isTerminal {
            for to in RideStatus.allCases {
                XCTAssertThrowsError(try RideStateMachine.transition(from: terminal, to: to, actor: .admin)) {
                    XCTAssertEqual($0 as? RideTransitionError, .alreadyTerminal(terminal))
                }
            }
        }
    }

    func testPassengerCannotDriveDriverStates() {
        XCTAssertThrowsError(try RideStateMachine.transition(from: .driverEnRoute, to: .driverArrived, actor: .passenger)) {
            XCTAssertEqual($0 as? RideTransitionError, .actorNotAllowed(actor: .passenger, from: .driverEnRoute, to: .driverArrived))
        }
        XCTAssertThrowsError(try RideStateMachine.transition(from: .inProgress, to: .completed, actor: .passenger))
        XCTAssertThrowsError(try RideStateMachine.transition(from: .driverArrived, to: .inProgress, actor: .system))
    }

    func testCannotSkipStates() {
        XCTAssertThrowsError(try RideStateMachine.transition(from: .driverAssigned, to: .inProgress, actor: .driver)) {
            XCTAssertEqual($0 as? RideTransitionError, .invalidTransition(from: .driverAssigned, to: .inProgress))
        }
        XCTAssertThrowsError(try RideStateMachine.transition(from: .requested, to: .completed, actor: .system))
    }

    func testPassengerCannotCancelInProgressTrip() {
        XCTAssertFalse(RideStateMachine.canTransition(from: .inProgress, to: .cancelled, actor: .passenger))
        XCTAssertTrue(RideStateMachine.canTransition(from: .inProgress, to: .cancelled, actor: .admin))
    }

    func testActiveAndMessagingFlags() {
        XCTAssertTrue(RideStatus.matching.isActive)
        XCTAssertFalse(RideStatus.completed.isActive)
        XCTAssertTrue(RideStatus.inProgress.allowsMessaging)
        XCTAssertFalse(RideStatus.paid.allowsMessaging)
        XCTAssertFalse(RideStatus.matching.allowsMessaging)
    }

    func testRideApplyRecordsEventsAndTimestamps() throws {
        let fare = try FareEngine().estimate(category: .mini, distanceMeters: 1000, durationSeconds: 300)
        let place = Place(name: "A", address: "A", coordinate: GeoPoint(latitude: 12.97, longitude: 77.59))
        var ride = Ride(id: "r1", passengerId: "p1", passengerName: "P", category: .mini, pickup: place, destination: place,
                        status: .requested, estimatedFare: fare, paymentMethod: .cash, idempotencyKey: "k", createdAt: Date())
        let t = Date(timeIntervalSince1970: 1_000)
        try ride.apply(.matching, actor: .system, at: t)
        try ride.apply(.driverAssigned, actor: .driver, at: t)
        XCTAssertEqual(ride.assignedAt, t)
        XCTAssertEqual(ride.events.map(\.status), [.matching, .driverAssigned])
        XCTAssertThrowsError(try ride.apply(.completed, actor: .driver, at: t))
        XCTAssertEqual(ride.status, .driverAssigned, "failed transition must not mutate state")
    }

    func testHappyPathSuccessorChainEndsAtPaid() {
        var s: RideStatus? = .requested
        var count = 0
        while let current = s, let next = RideStateMachine.happyPathSuccessor(of: current) { s = next; count += 1 }
        XCTAssertEqual(s, .paid)
        XCTAssertEqual(count, 8)
    }
}
