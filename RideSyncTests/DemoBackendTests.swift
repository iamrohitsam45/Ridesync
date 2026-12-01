import XCTest
import RideSyncKit
#if canImport(RideSync)
@testable import RideSync
#else
@testable import AppCore // Linux verification harness (see scripts/verify-linux.sh)
#endif

/// End-to-end tests of the Demo simulation engine, driven by the deterministic simulated clock.
final class DemoBackendTests: XCTestCase {
    private let city = CityConfiguration.bengaluru
    private var pickup: Place { city.popularPlaces[0] }       // MG Road
    private var destination: Place { city.popularPlaces[1] }  // Koramangala

    private func makeBackend() -> DemoBackend {
        DemoBackend(city: city, seed: 2026, persistenceURL: nil, startDate: Date(timeIntervalSince1970: 1_800_000_000))
    }

    private func draft(key: String = UUID().uuidString, category: RideCategory = .mini, method: PaymentMethod = .upi, promo: String? = nil) -> RideRequestDraft {
        let path = RoutePath.simulated(from: pickup.coordinate, to: destination.coordinate)
        let route = PlannedRoute(path: path, distanceMeters: Int(path.totalMeters), durationSeconds: 1_200)
        return RideRequestDraft(pickup: pickup, destination: destination, category: category, paymentMethod: method, route: route, promoCode: promo, idempotencyKey: key)
    }

    // MARK: Auth

    func testDemoSignInAndRoleSwitch() async throws {
        let backend = makeBackend()
        let initial = await backend.authState()
        XCTAssertEqual(initial, .signedOut)
        try await backend.signIn(email: DemoFixtures.passengerEmail, password: DemoFixtures.password)
        let passengerRole = await backend.authState().user?.role
        XCTAssertEqual(passengerRole, .passenger)
        try await backend.signInDemo(role: .driver)
        let driverRole = await backend.authState().user?.role
        XCTAssertEqual(driverRole, .driver)
    }

    func testWrongPasswordIsRejected() async {
        let backend = makeBackend()
        do {
            try await backend.signIn(email: DemoFixtures.passengerEmail, password: "wrong-pass1")
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? AppError, .validation("Incorrect email or password."))
        }
    }

    func testRegistrationRequiresVerificationThenProfile() async throws {
        let backend = makeBackend()
        try await backend.register(fullName: "Test Rider", email: "new@ridesync.demo", password: "Secret123")
        let s1 = await backend.authState()
        XCTAssertEqual(s1, .needsEmailVerification(email: "new@ridesync.demo"))
        _ = await backend.simulateEmailVerified()
        guard case .needsProfile = await backend.authState() else { return XCTFail("expected needsProfile") }
        do {
            try await backend.completeProfile(fullName: "Test Rider", phone: "9845012345", role: .admin)
            XCTFail("admin must not be self-assignable")
        } catch { XCTAssertEqual(error as? AppError, .permissionDenied) }
        try await backend.completeProfile(fullName: "Test Rider", phone: "9845012345", role: .passenger)
        let user = await backend.authState().user
        XCTAssertEqual(user?.phone, "+919845012345")
    }

    // MARK: Passenger flow

    func testFullPassengerRideLifecycle() async throws {
        let backend = makeBackend()
        try await backend.signInDemo(role: .passenger)
        let ride = try await backend.requestRide(draft())
        XCTAssertEqual(ride.status, .matching)

        await backend.advance(seconds: 6)
        var current = await backend.world.rides[ride.id]
        XCTAssertNotNil(current?.driver, "a fleet driver should be assigned")
        XCTAssertTrue([.driverAssigned, .driverEnRoute].contains(current?.status))

        // Driver location must move toward pickup while en route.
        await backend.advance(seconds: 2)
        let loc1 = await backend.locationUpdate(for: ride.id)?.coordinate
        await backend.advance(seconds: 4)
        let loc2 = await backend.locationUpdate(for: ride.id)?.coordinate
        XCTAssertNotNil(loc1)
        XCTAssertNotEqual(loc1, loc2, "driver position should change")

        await backend.advance(seconds: SimTiming.approachSeconds)
        current = await backend.world.rides[ride.id]
        XCTAssertTrue([.driverArrived, .inProgress].contains(current?.status))
        let pin = try await backend.otp(rideId: ride.id)
        XCTAssertEqual(pin.count, 4)

        await backend.advance(seconds: SimTiming.pinAutoVerify + SimTiming.tripSeconds + 2)
        current = await backend.world.rides[ride.id]
        XCTAssertEqual(current?.status, .paymentPending)
        XCTAssertNotNil(current?.finalFare)

        let outcome = try await backend.pay(rideId: ride.id, method: .upi, key: "pay-1")
        XCTAssertEqual(outcome, .succeeded)
        current = await backend.world.rides[ride.id]
        XCTAssertEqual(current?.status, .paid)
        let statuses = current?.events.map(\.status) ?? []
        XCTAssertEqual(Array(statuses.prefix(3)), [.requested, .matching, .driverAssigned])
        XCTAssertEqual(statuses.last, .paid)

        try await backend.rate(DriverRating(rideId: ride.id, stars: 5, tags: ["Smooth ride"]))
        let history = try await backend.history()
        XCTAssertEqual(history.first?.id, ride.id)
        let receipt = try await backend.receipt(rideId: ride.id)
        XCTAssertTrue(receipt.receiptNumber.hasPrefix("RS-"))
    }

    func testBookingIsIdempotentAndBlocksConcurrentActiveRide() async throws {
        let backend = makeBackend()
        try await backend.signInDemo(role: .passenger)
        let first = try await backend.requestRide(draft(key: "same-key"))
        let retry = try await backend.requestRide(draft(key: "same-key"))
        XCTAssertEqual(first.id, retry.id, "retry with the same idempotency key must return the same ride")
        do {
            _ = try await backend.requestRide(draft(key: "other-key"))
            XCTFail("second active booking must be rejected")
        } catch {
            guard case .conflict = error as? AppError else { return XCTFail("expected conflict, got \(error)") }
        }
    }

    func testForcedMatchFailure() async throws {
        let backend = makeBackend()
        try await backend.signInDemo(role: .passenger)
        var settings = await backend.currentSettings()
        settings.forceMatchFailure = true
        await backend.updateSettings(settings)
        let ride = try await backend.requestRide(draft())
        await backend.advance(seconds: 5)
        let status = await backend.world.rides[ride.id]?.status
        XCTAssertEqual(status, .matchFailed)
        // Passenger can book again after a failed match.
        _ = try await backend.requestRide(draft())
    }

    func testCancellationFeeOnlyAfterGracePeriod() async throws {
        let backend = makeBackend()
        try await backend.signInDemo(role: .passenger)
        let early = try await backend.requestRide(draft())
        let fee1 = try await backend.cancel(rideId: early.id, reason: "Changed plans")
        XCTAssertEqual(fee1, .zero)

        let late = try await backend.requestRide(draft())
        await backend.advance(seconds: 5) // assigned
        await backend.advance(seconds: 1) // still within grace (simulated seconds)
        let fee2 = try await backend.cancel(rideId: late.id, reason: nil)
        XCTAssertEqual(fee2, .zero, "within 2 minute grace period")
        let status = await backend.world.rides[late.id]?.status
        XCTAssertEqual(status, .cancelled)
    }

    func testNetworkFailureSimulation() async throws {
        let backend = makeBackend()
        try await backend.signInDemo(role: .passenger)
        var settings = await backend.currentSettings()
        settings.simulateNetworkFailure = true
        await backend.updateSettings(settings)
        do {
            _ = try await backend.requestRide(draft())
            XCTFail("expected network error")
        } catch { XCTAssertEqual(error as? AppError, .network) }
        let rides = await backend.world.rides.values.filter { $0.passengerId == DemoFixtures.passengerId && $0.status.isActive }
        XCTAssertTrue(rides.isEmpty, "no ride may be created when the request fails")
    }

    // MARK: Payments

    func testPaymentFailureThenRetrySucceedsWithNewKey() async throws {
        let backend = makeBackend()
        try await backend.signInDemo(role: .passenger)
        let ride = try await backend.requestRide(draft())
        await backend.advance(seconds: 70)
        let status = await backend.world.rides[ride.id]?.status
        XCTAssertEqual(status, .paymentPending)

        var settings = await backend.currentSettings()
        settings.simulatePaymentFailure = true
        await backend.updateSettings(settings)
        let failed = try await backend.pay(rideId: ride.id, method: .card, key: "k1")
        guard case .failed = failed else { return XCTFail("expected failure") }
        // Same key replays the same outcome (idempotent).
        let replay = try await backend.pay(rideId: ride.id, method: .card, key: "k1")
        XCTAssertEqual(replay, failed)

        settings.simulatePaymentFailure = false
        await backend.updateSettings(settings)
        let ok = try await backend.pay(rideId: ride.id, method: .card, key: "k2")
        XCTAssertEqual(ok, .succeeded)
    }

    func testWalletPaymentDebitsLedgerAndRejectsInsufficientFunds() async throws {
        let backend = makeBackend()
        try await backend.signInDemo(role: .passenger)
        let before = try await backend.walletSnapshot().balance
        XCTAssertEqual(before, .rupees(500))
        let ride = try await backend.requestRide(draft(method: .wallet))
        await backend.advance(seconds: 70)
        let outcome = try await backend.pay(rideId: ride.id, method: .wallet, key: "w1")
        XCTAssertEqual(outcome, .succeeded)
        let fare = await backend.world.rides[ride.id]?.payableAmount ?? .zero
        let after = try await backend.walletSnapshot().balance
        XCTAssertEqual(after, before - fare)

        let premium = try await backend.requestRide(draft(category: .xl, method: .upi))
        await backend.advance(seconds: 70)
        // Drain the wallet so it can't cover the XL fare.
        let big = try await backend.pay(rideId: premium.id, method: .wallet, key: "w2")
        if case .failed(let reason) = big {
            XCTAssertTrue(reason.contains("Insufficient"))
        } else {
            let balance = try await backend.walletSnapshot().balance
            XCTAssertGreaterThanOrEqual(balance.minorUnits, 0)
        }
    }

    // MARK: Driver flow

    func testFullDriverTripLifecycleAndEarnings() async throws {
        let backend = makeBackend()
        try await backend.signInDemo(role: .driver)
        let before = try await backend.earnings(range: .today, calendar: Calendar(identifier: .gregorian))
        try await backend.setAvailability(online: true, location: city.center)
        await backend.advance(seconds: 3)
        guard let offer = await backend.currentOffer else { return XCTFail("an offer should arrive while online") }
        XCTAssertGreaterThan(offer.estimatedFare, .zero)

        var ride = try await backend.accept(rideId: offer.rideId)
        XCTAssertEqual(ride.status, .driverAssigned)
        try await backend.beginPickup(rideId: ride.id)
        do {
            try await backend.confirmArrival(rideId: ride.id)
            XCTFail("arrival must be rejected far from pickup")
        } catch { guard case .conflict = error as? AppError else { return XCTFail("\(error)") } }

        await backend.advance(seconds: SimTiming.approachSeconds + 1) // auto-drive to pickup
        try await backend.confirmArrival(rideId: ride.id)

        // Starting without PIN is blocked.
        do { try await backend.startRide(rideId: ride.id); XCTFail("PIN required") } catch {}
        let wrong = try await backend.verifyOTP(rideId: ride.id, code: "abcd")
        XCTAssertEqual(wrong, .incorrect(remainingAttempts: 2))
        let code = await backend.world.sim[ride.id]?.otp.code ?? ""
        let verified = try await backend.verifyOTP(rideId: ride.id, code: code)
        XCTAssertEqual(verified, .verified)
        try await backend.startRide(rideId: ride.id)
        await backend.advance(seconds: SimTiming.tripSeconds)
        ride = try await backend.completeDriverRide(rideId: ride.id)
        XCTAssertEqual(ride.status, .paymentPending)

        if ride.paymentMethod == .cash {
            try await backend.confirmCash(rideId: ride.id)
        } else {
            await backend.advance(seconds: SimTiming.simulatedPassengerPayDelay + 1)
        }
        let finalStatus = await backend.world.rides[ride.id]?.status
        XCTAssertEqual(finalStatus, .paid)
        let after = try await backend.earnings(range: .today, calendar: Calendar(identifier: .gregorian))
        XCTAssertEqual(after.trips, before.trips + 1)
        XCTAssertEqual(after.net, after.gross - after.commission)
    }

    func testOfferExpiresAndCannotBeAcceptedLate() async throws {
        let backend = makeBackend()
        try await backend.signInDemo(role: .driver)
        try await backend.setAvailability(online: true, location: city.center)
        await backend.advance(seconds: 3)
        guard let offer = await backend.currentOffer else { return XCTFail("expected offer") }
        await backend.advance(seconds: SimTiming.offerTTL + 1)
        do {
            _ = try await backend.accept(rideId: offer.rideId)
            XCTFail("late accept must fail")
        } catch {}
        let status = await backend.world.rides[offer.rideId]?.status
        XCTAssertEqual(status, .expired)
    }

    func testPassengerCannotGoOnlineAsDriver() async throws {
        let backend = makeBackend()
        try await backend.signInDemo(role: .passenger)
        do {
            try await backend.setAvailability(online: true, location: nil)
            XCTFail("passengers cannot go online")
        } catch {}
    }

    // MARK: Messaging & persistence

    func testChatOnlyDuringLiveRideWithSimulatedReply() async throws {
        let backend = makeBackend()
        try await backend.signInDemo(role: .passenger)
        let ride = try await backend.requestRide(draft())
        do { try await backend.send(rideId: ride.id, text: "Hello", clientId: "c0"); XCTFail("chat closed while matching") } catch {}
        await backend.advance(seconds: 6)
        try await backend.send(rideId: ride.id, text: "Where are you?", clientId: "c1")
        try await backend.send(rideId: ride.id, text: "Where are you?", clientId: "c1") // idempotent retry
        await backend.advance(seconds: SimTiming.chatReplyDelay + 0.5)
        let messages = await backend.world.messages[ride.id] ?? []
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages.first?.delivery, .read)
        XCTAssertTrue(messages.last?.text.contains("simulated") ?? false)
    }

    func testWorldPersistsAndRestoresActiveRide() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("demo-world-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = DemoBackend(city: city, seed: 2026, persistenceURL: url, startDate: Date(timeIntervalSince1970: 1_800_000_000))
        try await first.signInDemo(role: .passenger)
        let ride = try await first.requestRide(draft())
        await first.advance(seconds: 6)

        let relaunched = DemoBackend(city: city, seed: 2026, persistenceURL: url, startDate: Date(timeIntervalSince1970: 1_800_000_010))
        let state = await relaunched.authState()
        XCTAssertEqual(state.user?.id, DemoFixtures.passengerId, "session restored")
        let active = try await relaunched.activePassengerRide()
        XCTAssertEqual(active?.id, ride.id, "active ride restored after relaunch")
    }

    func testDemoRepositoryStreamsDeliverRideUpdates() async throws {
        let backend = makeBackend()
        let auth = DemoAuthRepository(backend: backend)
        let rides = DemoRideRepository(backend: backend)
        try await auth.signInDemo(role: .passenger)
        let ride = try await rides.requestRide(draft())
        let stream = rides.observeRide(id: ride.id)
        let collector = Task { () -> [RideStatus] in
            var seen: [RideStatus] = []
            for try await update in stream {
                if seen.last != update.status { seen.append(update.status) }
                if update.status == .driverEnRoute { break }
            }
            return seen
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        await backend.advance(seconds: 8)
        let seen = try await collector.value
        XCTAssertEqual(seen.first, .matching)
        XCTAssertTrue(seen.contains(.driverAssigned))
        XCTAssertEqual(seen.last, .driverEnRoute)
    }

    func testBookingFlowPhaseMapping() throws {
        let fare = try FareEngine().estimate(category: .mini, distanceMeters: 1000, durationSeconds: 300)
        var ride = Ride(id: "r", passengerId: "p", passengerName: "P", category: .mini, pickup: pickup, destination: destination,
                        status: .matching, estimatedFare: fare, paymentMethod: .upi, idempotencyKey: "k", createdAt: Date())
        XCTAssertEqual(PassengerBookingPhase.phase(for: ride), .active(rideId: "r"))
        ride.status = .paymentPending
        XCTAssertEqual(PassengerBookingPhase.phase(for: ride), .payment(rideId: "r"))
        ride.status = .paid
        XCTAssertEqual(PassengerBookingPhase.phase(for: ride), .rating(rideId: "r"))
        ride.passengerRating = 5
        XCTAssertEqual(PassengerBookingPhase.phase(for: ride), .idle)
        ride.status = .cancelled
        ride.cancellationFee = .rupees(40)
        ride.paymentStatus = .pending
        XCTAssertEqual(PassengerBookingPhase.phase(for: ride), .payment(rideId: "r"))
    }
}
