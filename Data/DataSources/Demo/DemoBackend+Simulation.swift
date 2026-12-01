import Foundation
import RideSyncKit

/// Phase timings (simulated seconds at speedMultiplier 1). Compressed so a full demo ride takes ~1 minute.
enum SimTiming {
    static let matchingDelay = 3.0
    static let matchingTimeout = 15.0
    static let assignToEnRoute = 1.5
    static let approachSeconds = 18.0
    static let pinAutoVerify = 6.0
    static let tripSeconds = 28.0
    static let offerTTL = 15.0
    static let simulatedPassengerPayDelay = 3.0
    static let chatReplyDelay = 2.5
}

extension DemoBackend {
    /// One simulation step. Moves the fleet, advances rides, emits updates.
    func tick(dt: Double) {
        let scaled = dt * max(0.1, settings.speedMultiplier)
        world.clock = world.clock.addingTimeInterval(scaled)
        moveFleet(dt: scaled)
        for rideId in Array(world.sim.keys) {
            advanceRide(rideId, dt: scaled)
        }
        advanceDriverMode(dt: scaled)
        processPendingChatReplies()
        for (_, observer) in vehicleObservers {
            observer.continuation.yield(visibleVehicles(category: observer.category, center: observer.center))
        }
        for (rideId, observers) in locationObservers {
            guard let update = locationUpdate(for: rideId) else { continue }
            observers.values.forEach { $0.yield(update) }
        }
        saveIfNeeded()
    }

    // MARK: Fleet movement

    func moveFleet(dt: Double) {
        for index in fleet.indices where fleet[index].busyRideId == nil {
            var v = fleet[index]
            let total = max(v.route.totalMeters, 1)
            v.progress += visualSpeed(for: v.category) * dt / total
            if v.progress >= 1 {
                let next = DemoBackend.randomPoint(near: city.center, maxMeters: 3_500, rng: &rng)
                v.route = RoutePath.simulated(from: v.position, to: next, seed: UInt64.random(in: 0...UInt64(UInt32.max), using: &rng))
                v.progress = 0
            }
            let position = v.route.position(atFraction: v.progress)
            v.heading = Geo.interpolateHeading(v.heading, position.heading, fraction: 0.5)
            v.position = position.point
            fleet[index] = v
        }
    }

    // MARK: Ride progression

    func advanceRide(_ rideId: String, dt: Double) {
        guard var ride = world.rides[rideId], var sim = world.sim[rideId] else { return }
        if ride.status.isTerminal { world.sim[rideId] = nil; return }
        sim.secondsInStatus += dt
        let before = ride.status

        switch ride.status {
        case .requested:
            try? ride.apply(.matching, actor: .system, at: now)
        case .matching:
            if sim.isDriverModeRide {
                // Driver-mode rides wait for the human driver; expire with the offer.
                if let expires = sim.offerExpiresAt, now > expires {
                    try? ride.apply(.expired, actor: .system, at: now, note: "Offer not accepted in time")
                    if currentOffer?.rideId == rideId { currentOffer = nil; broadcastOffer() }
                }
            } else if sim.secondsInStatus >= SimTiming.matchingDelay {
                matchPassengerRide(&ride, &sim)
            }
        case .driverAssigned:
            if sim.isDriverModeRide { break } // the driver taps "Start navigation"
            if sim.secondsInStatus >= SimTiming.assignToEnRoute { try? ride.apply(.driverEnRoute, actor: .driver, at: now) }
        case .driverEnRoute:
            if !sim.isDriverModeRide || settings.autoDrive {
                moveAlong(route: sim.approachRoute, seconds: SimTiming.approachSeconds, dt: dt, sim: &sim)
            }
            if !sim.isDriverModeRide && sim.progress >= 1 {
                try? ride.apply(.driverArrived, actor: .driver, at: now)
            }
        case .driverArrived:
            // Passenger mode: the simulated driver "receives" the PIN from the passenger and verifies it.
            if !sim.isDriverModeRide && sim.secondsInStatus >= SimTiming.pinAutoVerify {
                let code = sim.otp.code
                if sim.otp.verify(code, at: now) == .verified {
                    try? ride.apply(.inProgress, actor: .driver, at: now, note: "PIN verified")
                }
            }
        case .inProgress:
            if !sim.isDriverModeRide || settings.autoDrive {
                moveAlong(route: sim.tripRoute, seconds: SimTiming.tripSeconds, dt: dt, sim: &sim)
            }
            if !sim.isDriverModeRide && sim.progress >= 1 {
                completeRideInternal(&ride, &sim)
            }
        case .paymentPending:
            // Driver mode: the simulated passenger pays digitally after a short delay; cash waits for the driver.
            if sim.isDriverModeRide && ride.paymentMethod != .cash && sim.secondsInStatus >= SimTiming.simulatedPassengerPayDelay {
                markPaid(&ride)
            }
        case .completed, .paid, .cancelled, .expired, .matchFailed:
            break
        }

        if ride.status != before {
            sim.secondsInStatus = 0
            if ride.status == .driverEnRoute || ride.status == .inProgress { sim.progress = 0 }
            notifyStatusChange(ride)
        }
        world.sim[rideId] = ride.status.isTerminal ? nil : sim
        if ride.status.isTerminal { releaseVehicle(for: rideId) }
        if ride.status != before { publish(ride: ride) } else { world.rides[rideId] = ride }
    }

    func moveAlong(route: RoutePath?, seconds: Double, dt: Double, sim: inout SimRideState) {
        guard let route else { return }
        sim.progress = min(1, sim.progress + dt / seconds)
        let position = route.position(atFraction: sim.progress)
        sim.driverHeading = Geo.interpolateHeading(sim.driverHeading, position.heading, fraction: 0.6)
        sim.driverLocation = position.point
        if sim.isDriverModeRide {
            driverLocation = position.point
            driverHeading = sim.driverHeading
        } else if let vid = sim.vehicleId, let idx = fleet.firstIndex(where: { $0.id == vid }) {
            fleet[idx].position = position.point
            fleet[idx].heading = sim.driverHeading
        }
    }

    func matchPassengerRide(_ ride: inout Ride, _ sim: inout SimRideState) {
        if settings.forceMatchFailure {
            settings.forceMatchFailure = false
            try? ride.apply(.matchFailed, actor: .system, at: now, note: "Simulated: no drivers available")
            return
        }
        let candidates = fleet.filter { $0.busyRideId == nil }.map {
            DriverCandidate(id: $0.id, location: $0.position, category: $0.category, lastUpdated: now, rating: $0.rating)
        }
        let attempt = Int(sim.secondsInStatus / 5)
        let ranked = DriverMatcher.rank(candidates, for: MatchRequest(pickup: ride.pickup.coordinate, category: ride.category, now: now,
                                                                       radiusMeters: DriverMatcher.radiusForAttempt(attempt), limit: 1))
        guard let best = ranked.first, let index = fleet.firstIndex(where: { $0.id == best.driver.id }) else {
            if sim.secondsInStatus >= SimTiming.matchingTimeout {
                try? ride.apply(.matchFailed, actor: .system, at: now, note: "No drivers nearby")
            }
            return
        }
        guard settings.autoAcceptRides else { return } // developer panel can accept manually
        assign(vehicleIndex: index, to: &ride, sim: &sim)
    }

    func assign(vehicleIndex index: Int, to ride: inout Ride, sim: inout SimRideState) {
        let vehicle = fleet[index]
        fleet[index].busyRideId = ride.id
        ride.driver = AssignedDriver(driverId: vehicle.id, name: vehicle.driverName, rating: vehicle.rating,
                                     vehicle: vehicle.vehicle, phoneMasked: Validator.maskedPhone(vehicle.phone))
        try? ride.apply(.driverAssigned, actor: .driver, at: now)
        sim.vehicleId = vehicle.id
        sim.driverLocation = vehicle.position
        sim.driverHeading = vehicle.heading
        sim.approachRoute = RoutePath.simulated(from: vehicle.position, to: ride.pickup.coordinate, seed: UInt64(abs(ride.id.hashValue % 10_000)))
        sim.progress = 0
    }

    /// Developer panel: manually accept the pending passenger request (when auto-accept is off).
    func forceAcceptPendingPassengerRide() {
        guard let (rideId, _) = world.rides.first(where: { $0.value.status == .matching && world.sim[$0.key]?.isDriverModeRide == false }),
              var ride = world.rides[rideId], var sim = world.sim[rideId] else { return }
        let candidates = fleet.enumerated().filter { $0.element.busyRideId == nil && $0.element.category == ride.category }
        guard let nearest = candidates.min(by: { Geo.distanceMeters($0.element.position, ride.pickup.coordinate) < Geo.distanceMeters($1.element.position, ride.pickup.coordinate) }) else { return }
        assign(vehicleIndex: nearest.offset, to: &ride, sim: &sim)
        sim.secondsInStatus = 0
        world.sim[rideId] = sim
        notifyStatusChange(ride)
        publish(ride: ride)
    }

    /// Developer panel: jump the passenger's active ride to its next happy-path state.
    func skipToNextState() {
        guard let (rideId, _) = world.rides.first(where: { $0.value.status.isActive && world.sim[$0.key] != nil }), var sim = world.sim[rideId] else { return }
        switch world.rides[rideId]?.status {
        case .matching: sim.secondsInStatus = SimTiming.matchingTimeout
        case .driverEnRoute, .inProgress: sim.progress = 0.999
        default: sim.secondsInStatus = 60
        }
        world.sim[rideId] = sim
        advanceRide(rideId, dt: 0.01)
    }

    func completeRideInternal(_ ride: inout Ride, _ sim: inout SimRideState) {
        let estimate = ride.estimatedFare
        let promo: Promotion? = estimate.promoCode.flatMap { DemoBackend.promotions[$0] }
        let final = (try? fareEngine.estimate(category: ride.category, distanceMeters: estimate.distanceMeters, durationSeconds: estimate.durationSeconds,
                                              surgeBasisPoints: estimate.surgeBasisPoints, promotion: promo)) ?? estimate
        ride.finalFare = final
        try? ride.apply(.completed, actor: .driver, at: now)
        try? ride.apply(.paymentPending, actor: .system, at: now)
        ride.paymentStatus = .pending
        releaseVehicle(for: ride.id, at: ride.destination.coordinate)
    }

    func markPaid(_ ride: inout Ride) {
        ride.paymentStatus = .succeeded
        if ride.status == .paymentPending { try? ride.apply(.paid, actor: .system, at: now) }
    }

    func releaseVehicle(for rideId: String, at location: GeoPoint? = nil) {
        guard let index = fleet.firstIndex(where: { $0.busyRideId == rideId }) else { return }
        fleet[index].busyRideId = nil
        if let location {
            fleet[index].position = location
            fleet[index].route = RoutePath.simulated(from: location, to: DemoBackend.randomPoint(near: city.center, maxMeters: 3_500, rng: &rng))
            fleet[index].progress = 0
        }
    }

    func notifyStatusChange(_ ride: Ride) {
        let recipient = world.sim[ride.id]?.isDriverModeRide == true ? (ride.driver?.driverId ?? DemoFixtures.driverId) : ride.passengerId
        let title: String
        switch ride.status {
        case .driverAssigned: title = "\(ride.driver?.name ?? "Your driver") is assigned"
        case .driverArrived: title = "Your driver has arrived"
        case .inProgress: title = "Trip started"
        case .paymentPending: title = "Trip completed — payment due"
        case .paid: title = "Payment received"
        case .cancelled: title = "Ride cancelled"
        case .matchFailed: title = "No drivers available"
        case .expired: title = "Request expired"
        default: return
        }
        notify(recipient, title: title, body: "\(ride.pickup.name) → \(ride.destination.name)")
    }

    // MARK: Driver mode

    func advanceDriverMode(dt: Double) {
        guard driverOnline else { return }
        world.driverOnlineSeconds[DemoFixtures.driverId, default: 0] += dt
        if let offer = currentOffer, now > offer.expiresAt {
            currentOffer = nil
            broadcastOffer()
        }
        guard currentOffer == nil, driverActiveRide() == nil else { secondsSinceLastOffer = 0; return }
        secondsSinceLastOffer += dt
        if secondsSinceLastOffer >= settings.offerIntervalSeconds {
            secondsSinceLastOffer = 0
            generateOffer()
        }
    }

    /// Creates a simulated passenger request near the online demo driver.
    func generateOffer() {
        let pickupPoint = DemoBackend.randomPoint(near: driverLocation, maxMeters: 1_500, minMeters: 400, rng: &rng)
        let candidates = city.popularPlaces.filter { Geo.distanceMeters($0.coordinate, pickupPoint) > 2_000 && Geo.distanceMeters($0.coordinate, pickupPoint) < 20_000 }
        guard let destination = candidates.randomElement(using: &rng) else { return }
        let pickup = Place(id: nextId("pick"), name: "Pickup near \(nearestLandmark(to: pickupPoint))", address: "Bengaluru", coordinate: pickupPoint)
        let category = DemoFixtures.driverVehicle.category
        let route = RoutePath.simulated(from: pickupPoint, to: destination.coordinate, seed: UInt64.random(in: 0...99_999, using: &rng))
        let distance = Int(route.totalMeters)
        let duration = Int(Double(distance) / (category.averageSpeedKmh / 3.6))
        guard let fare = try? fareEngine.estimate(category: category, distanceMeters: min(distance, FareEngine.maxDistanceMeters), durationSeconds: min(duration, FareEngine.maxDurationSeconds)) else { return }
        let rideId = nextId("ride")
        let name = DemoFixtures.passengerNames.randomElement(using: &rng) ?? "Passenger"
        var ride = Ride(id: rideId, passengerId: "sim-\(rideId)", passengerName: "\(name) (simulated)", category: category, pickup: pickup,
                        destination: destination, status: .requested, estimatedFare: fare, paymentMethod: [.upi, .cash, .card, .wallet].randomElement(using: &rng) ?? .upi,
                        idempotencyKey: rideId, createdAt: now, routeIsSimulated: true)
        try? ride.apply(.matching, actor: .system, at: now)
        let expires = now.addingTimeInterval(SimTiming.offerTTL)
        var otpRng = rng
        let otp = RideOTP.generate(issuedAt: now, using: &otpRng)
        rng = otpRng
        world.sim[rideId] = SimRideState(vehicleId: nil, tripRoute: route, otp: otp, driverLocation: driverLocation, isDriverModeRide: true, offerExpiresAt: expires)
        world.rides[rideId] = ride
        let toPickup = Geo.distanceMeters(driverLocation, pickupPoint)
        currentOffer = RideOffer(rideId: rideId, category: category, pickupName: pickup.name, pickupCoordinate: pickupPoint, destinationName: destination.name,
                                 distanceToPickupMeters: Int(toPickup), etaSeconds: DriverMatcher.etaSeconds(distanceMeters: toPickup, category: category),
                                 estimatedFare: fare.total, tripDistanceMeters: distance, passengerFirstName: name, expiresAt: expires)
        broadcastOffer()
        markDirty()
    }

    func nearestLandmark(to point: GeoPoint) -> String {
        city.popularPlaces.min { Geo.distanceMeters($0.coordinate, point) < Geo.distanceMeters($1.coordinate, point) }?.name ?? city.name
    }

    // MARK: Chat auto-replies (simulated counterpart)

    func processPendingChatReplies() {
        for (rideId, list) in world.messages {
            guard let last = list.last, last.senderId == world.currentUserId, let ride = world.rides[rideId], ride.status.allowsMessaging else { continue }
            let age = now.timeIntervalSince(last.sentAt)
            let typing = age > 0.8 && age < SimTiming.chatReplyDelay
            typingObservers[rideId]?.values.forEach { $0.yield(typing) }
            guard age >= SimTiming.chatReplyDelay else { continue }
            var updated = list.map { message -> ChatMessage in
                var m = message
                if m.senderId == world.currentUserId { m.delivery = .read }
                return m
            }
            let counterpart = ride.passengerId == world.currentUserId ? (ride.driver?.driverId ?? "driver") : ride.passengerId
            updated.append(ChatMessage(rideId: rideId, senderId: counterpart, text: DemoBackend.autoReply(to: last.text, fromDriver: counterpart != ride.passengerId),
                                       sentAt: now, delivery: .sent))
            world.messages[rideId] = updated
            typingObservers[rideId]?.values.forEach { $0.yield(false) }
            broadcastMessages(rideId)
        }
    }

    static func autoReply(to text: String, fromDriver: Bool) -> String {
        let lower = text.lowercased()
        if fromDriver {
            if lower.contains("where") { return "I'm 2 minutes away, coming via the main road. (simulated reply)" }
            if lower.contains("wait") { return "No problem, I'll wait. (simulated reply)" }
            return "Okay, see you soon! (simulated reply)"
        }
        if lower.contains("reached") || lower.contains("arrived") { return "Coming down now! (simulated reply)" }
        return "Thanks, see you there. (simulated reply)"
    }

    static let promotions: [String: Promotion] = [
        "WELCOME50": .flat(code: "WELCOME50", amount: .rupees(50)),
        "SAVE20": .percentage(code: "SAVE20", basisPoints: 2_000, maxDiscount: .rupees(60)),
        "RIDESYNC10": .percentage(code: "RIDESYNC10", basisPoints: 1_000, maxDiscount: .rupees(40))
    ]
}
