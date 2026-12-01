import Foundation
import RideSyncKit

// MARK: - Auth (Demo only — never used in Firebase environments)

extension DemoBackend {
    func signIn(email: String, password: String) throws {
        try checkNetwork()
        try Validator.email(email)
        let normalized = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard let (id, account) = world.accounts.first(where: { $0.value.profile.email.lowercased() == normalized }),
              account.password == password else {
            throw AppError.validation("Incorrect email or password.")
        }
        world.currentUserId = id
        markDirty(); saveIfNeeded()
        broadcastAuth()
    }

    func register(fullName: String, email: String, password: String) throws {
        try checkNetwork()
        try Validator.name(fullName)
        try Validator.email(email)
        try Validator.password(password)
        let normalized = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard !world.accounts.values.contains(where: { $0.profile.email.lowercased() == normalized }) else {
            throw AppError.conflict("An account with this email already exists.")
        }
        let id = nextId("user")
        let profile = UserProfile(id: id, fullName: fullName.trimmingCharacters(in: .whitespaces), email: normalized, role: .passenger,
                                  isEmailVerified: false, createdAt: now)
        world.accounts[id] = DemoAccount(profile: profile, password: password, profileCompleted: false)
        world.currentUserId = id
        world.wallets[id] = WalletLedger()
        markDirty(); saveIfNeeded()
        broadcastAuth()
    }

    /// Demo: the "verification link" is simulated when the user taps "I've verified".
    func simulateEmailVerified() -> Bool {
        guard let id = world.currentUserId else { return false }
        world.accounts[id]?.profile.isEmailVerified = true
        markDirty(); saveIfNeeded()
        broadcastAuth()
        return true
    }

    func completeProfile(fullName: String, phone: String, role: UserRole) throws {
        try checkNetwork()
        guard role != .admin else { throw AppError.permissionDenied } // never self-assignable
        guard let id = world.currentUserId, var account = world.accounts[id] else { throw AppError.unauthenticated }
        try Validator.name(fullName)
        let normalizedPhone = try Validator.normalizedIndianPhone(phone)
        account.profile.fullName = fullName
        account.profile.phone = normalizedPhone
        account.profile.role = role
        account.profile.acceptedTermsAt = now
        account.profileCompleted = true
        world.accounts[id] = account
        markDirty(); saveIfNeeded()
        broadcastAuth()
    }

    func signInDemo(role: UserRole) throws {
        try checkNetwork()
        driverOnline = false
        currentOffer = nil
        world.currentUserId = role == .driver ? DemoFixtures.driverId : DemoFixtures.passengerId
        markDirty(); saveIfNeeded()
        broadcastAuth()
        broadcastOffer()
    }

    /// Demo phone OTP: the SMS code is always 123456 (shown in the UI as a demo hint).
    func confirmPhone(code: String) throws {
        try checkNetwork()
        guard code == "123456" else { throw AppError.validation("Incorrect code. In Demo mode the code is 123456.") }
        world.currentUserId = DemoFixtures.passengerId
        markDirty(); saveIfNeeded()
        broadcastAuth()
    }

    func signOut() {
        driverOnline = false
        currentOffer = nil
        world.currentUserId = nil
        markDirty(); saveIfNeeded()
        broadcastAuth()
    }

    func deleteAccount() throws {
        try checkNetwork()
        let user = try requireUser()
        if world.rides.values.contains(where: { ($0.passengerId == user.id || $0.driver?.driverId == user.id) && $0.status.isActive }) {
            throw AppError.conflict("Finish or cancel your active ride before deleting your account.")
        }
        guard user.id != DemoFixtures.passengerId && user.id != DemoFixtures.driverId else {
            throw AppError.unsupported("The built-in demo accounts can't be deleted. Register a new demo account to try deletion.")
        }
        world.accounts[user.id] = nil
        world.savedPlaces[user.id] = nil
        world.notifications[user.id] = nil
        world.wallets[user.id] = nil
        world.currentUserId = nil
        markDirty(); saveIfNeeded()
        broadcastAuth()
    }

    func updateTrustedContacts(_ contacts: [TrustedContact]) throws {
        let user = try requireUser()
        guard contacts.count <= 5 else { throw AppError.validation("You can add up to 5 trusted contacts.") }
        world.accounts[user.id]?.profile.trustedContacts = contacts
        markDirty(); saveIfNeeded()
        broadcastAuth()
    }
}

// MARK: - Passenger rides

extension DemoBackend {
    func estimate(route: PlannedRoute, promoCode: String?) throws -> FareQuote {
        try checkNetwork()
        let promo: Promotion? = try promoCode.map { try self.promotion(for: $0) }
        let estimates = try fareEngine.estimates(distanceMeters: min(route.distanceMeters, FareEngine.maxDistanceMeters),
                                                 durationSeconds: min(route.durationSeconds, FareEngine.maxDurationSeconds), promotion: promo)
        return FareQuote(estimates: estimates, promoCode: promo?.code, quotedAt: now)
    }

    func promotion(for code: String) throws -> Promotion {
        let normalized = code.trimmingCharacters(in: .whitespaces).uppercased()
        guard let promo = DemoBackend.promotions[normalized] else { throw AppError.notFound("Promo code is invalid or expired.") }
        return promo
    }

    func requestRide(_ draft: RideRequestDraft) throws -> Ride {
        try checkNetwork()
        let user = try requireUser()
        guard user.role == .passenger else { throw AppError.permissionDenied }
        // Idempotency: a retry with the same key returns the original ride.
        if let existing = world.rides.values.first(where: { $0.passengerId == user.id && $0.idempotencyKey == draft.idempotencyKey }) {
            return existing
        }
        if let active = world.rides.values.first(where: { $0.passengerId == user.id && $0.status.isActive }) {
            throw AppError.conflict("You already have an active ride (\(active.pickup.name) → \(active.destination.name)).")
        }
        let promo: Promotion? = try draft.promoCode.map { try self.promotion(for: $0) }
        let fare = try fareEngine.estimate(category: draft.category, distanceMeters: min(draft.route.distanceMeters, FareEngine.maxDistanceMeters),
                                           durationSeconds: min(draft.route.durationSeconds, FareEngine.maxDurationSeconds), promotion: promo)
        if draft.paymentMethod == .wallet, (world.wallets[user.id]?.balance ?? .zero) < fare.total {
            throw AppError.paymentFailed("Wallet balance is lower than the estimated fare. Top up or choose another method.")
        }
        let id = nextId("ride")
        var ride = Ride(id: id, passengerId: user.id, passengerName: user.fullName, category: draft.category, pickup: draft.pickup,
                        destination: draft.destination, status: .requested, estimatedFare: fare, paymentMethod: draft.paymentMethod,
                        idempotencyKey: draft.idempotencyKey, createdAt: now, routeIsSimulated: draft.route.isSimulated)
        ride.events.append(RideLifecycleEvent(status: .requested, actor: .passenger, at: now))
        try ride.apply(.matching, actor: .system, at: now)
        var otpRng = rng
        let otp = RideOTP.generate(issuedAt: now, using: &otpRng)
        rng = otpRng
        world.sim[id] = SimRideState(vehicleId: nil, tripRoute: draft.route.path, otp: otp, isDriverModeRide: false)
        publish(ride: ride)
        return ride
    }

    func activePassengerRide() throws -> Ride? {
        try checkNetwork()
        let user = try requireUser()
        return world.rides.values
            .filter { $0.passengerId == user.id }
            .filter { $0.status.isActive || $0.status == .paymentPending || ($0.status == .paid && $0.passengerRating == nil && now.timeIntervalSince($0.completedAt ?? $0.createdAt) < 600) }
            .sorted { $0.createdAt > $1.createdAt }
            .first
    }

    func otp(rideId: String) throws -> String {
        let user = try requireUser()
        guard let ride = world.rides[rideId], ride.passengerId == user.id, let sim = world.sim[rideId] else { throw AppError.notFound("PIN not available.") }
        return sim.otp.code
    }

    func cancel(rideId: String, reason: String?) throws -> Money {
        try checkNetwork()
        let user = try requireUser()
        guard var ride = world.rides[rideId] else { throw AppError.notFound("Ride not found.") }
        let actor: RideActor
        if ride.passengerId == user.id { actor = .passenger } else if ride.driver?.driverId == user.id { actor = .driver } else { throw AppError.permissionDenied }
        let seconds = Int(now.timeIntervalSince(ride.assignedAt ?? now))
        let fee = fareEngine.cancellationFee(category: ride.category, status: ride.status, secondsSinceAssignment: seconds, cancelledBy: actor)
        try ride.apply(.cancelled, actor: actor, at: now, note: reason)
        ride.cancellationFee = fee
        ride.paymentStatus = fee > .zero ? .pending : nil
        world.sim[rideId] = nil
        releaseVehicle(for: rideId)
        if currentOffer?.rideId == rideId { currentOffer = nil; broadcastOffer() }
        notifyStatusChange(ride)
        publish(ride: ride)
        return fee
    }

    func rate(_ rating: DriverRating) throws {
        try checkNetwork()
        let user = try requireUser()
        guard rating.isValid else { throw AppError.validation("Please choose 1–5 stars.") }
        guard var ride = world.rides[rating.rideId], ride.passengerId == user.id else { throw AppError.permissionDenied }
        guard [.completed, .paymentPending, .paid].contains(ride.status) else { throw AppError.conflict("You can rate after the trip is completed.") }
        guard ride.passengerRating == nil else { throw AppError.conflict("You've already rated this trip.") }
        ride.passengerRating = rating.stars
        publish(ride: ride)
    }

    func history() throws -> [Ride] {
        try checkNetwork()
        let user = try requireUser()
        return world.rides.values
            .filter { ($0.passengerId == user.id || $0.driver?.driverId == user.id) && ($0.status.isTerminal || $0.status == .paymentPending) }
            .sorted { $0.createdAt > $1.createdAt }
    }
}

// MARK: - Driver

extension DemoBackend {
    func driverProfile() throws -> DriverProfile? {
        let user = try requireUser()
        return world.driverProfiles[user.id]
    }

    func registerDriver(fullName: String, phone: String, licenseNumber: String) throws -> DriverProfile {
        try checkNetwork()
        let user = try requireUser()
        guard user.role == .driver else { throw AppError.permissionDenied }
        try Validator.name(fullName)
        try Validator.license(licenseNumber)
        let normalizedPhone = try Validator.normalizedIndianPhone(phone)
        var profile = world.driverProfiles[user.id] ?? DriverProfile(id: user.id, fullName: fullName, phone: normalizedPhone, licenseNumber: licenseNumber,
                                                                      verificationStatus: .notSubmitted, vehicle: nil)
        profile.fullName = fullName
        profile.phone = normalizedPhone
        profile.licenseNumber = licenseNumber.uppercased()
        world.driverProfiles[user.id] = profile
        markDirty(); saveIfNeeded()
        return profile
    }

    func registerVehicle(_ vehicle: Vehicle) throws -> DriverProfile {
        try checkNetwork()
        let user = try requireUser()
        guard var profile = world.driverProfiles[user.id] else { throw AppError.conflict("Complete driver registration first.") }
        let registration = try Validator.normalizedRegistration(vehicle.registrationNumber)
        profile.vehicle = Vehicle(id: vehicle.id, make: vehicle.make, model: vehicle.model, color: vehicle.color, registrationNumber: registration,
                                  category: vehicle.category, year: vehicle.year)
        // Demo: verification is simulated as instant approval once documents are uploaded (clearly labelled in the UI).
        profile.verificationStatus = profile.uploadedDocuments.count >= 2 ? .verified : .pending
        world.driverProfiles[user.id] = profile
        markDirty(); saveIfNeeded()
        return profile
    }

    func uploadDocument(name: String, byteCount: Int) throws {
        try checkNetwork()
        let user = try requireUser()
        guard byteCount > 0, byteCount < 10 * 1024 * 1024 else { throw AppError.validation("Documents must be under 10 MB.") }
        guard var profile = world.driverProfiles[user.id] else { throw AppError.conflict("Complete driver registration first.") }
        if !profile.uploadedDocuments.contains(name) { profile.uploadedDocuments.append(name) }
        if profile.vehicle != nil && profile.uploadedDocuments.count >= 2 { profile.verificationStatus = .verified }
        world.driverProfiles[user.id] = profile
        markDirty(); saveIfNeeded()
    }

    func setAvailability(online: Bool, location: GeoPoint?) throws {
        try checkNetwork()
        let user = try requireUser()
        guard user.role == .driver, world.driverProfiles[user.id]?.verificationStatus == .verified else {
            throw AppError.conflict("Your driver account must be verified before going online.")
        }
        if let location, city.contains(location) { driverLocation = location }
        driverOnline = online
        secondsSinceLastOffer = online ? settings.offerIntervalSeconds - 2 : 0
        if !online, currentOffer != nil { currentOffer = nil; broadcastOffer() }
    }

    func isDriverOnline() -> Bool { driverOnline }

    func publishDriverLocation(_ location: GeoPoint, heading: Double) {
        guard !settings.autoDrive, city.contains(location) else { return }
        driverLocation = location
        driverHeading = heading
        if let ride = driverActiveRide(), var sim = world.sim[ride.id] {
            sim.driverLocation = location
            sim.driverHeading = heading
            world.sim[ride.id] = sim
        }
    }

    func accept(rideId: String) throws -> Ride {
        try checkNetwork()
        let user = try requireUser()
        guard let offer = currentOffer, offer.rideId == rideId else { throw AppError.conflict("This request is no longer available.") }
        guard now <= offer.expiresAt else {
            currentOffer = nil; broadcastOffer()
            throw AppError.expired("This request expired.")
        }
        guard driverActiveRide() == nil else { throw AppError.conflict("Finish your current trip first.") }
        guard var ride = world.rides[rideId], var sim = world.sim[rideId], let profile = world.driverProfiles[user.id], let vehicle = profile.vehicle else {
            throw AppError.notFound("Ride not found.")
        }
        ride.driver = AssignedDriver(driverId: user.id, name: profile.fullName, rating: profile.rating, vehicle: vehicle,
                                     phoneMasked: Validator.maskedPhone(profile.phone))
        try ride.apply(.driverAssigned, actor: .driver, at: now)
        sim.driverLocation = driverLocation
        sim.approachRoute = RoutePath.simulated(from: driverLocation, to: ride.pickup.coordinate, seed: UInt64.random(in: 0...99_999, using: &rng))
        sim.offerExpiresAt = nil
        sim.progress = 0
        sim.secondsInStatus = 0
        world.sim[rideId] = sim
        currentOffer = nil
        broadcastOffer()
        publish(ride: ride)
        return ride
    }

    func reject(rideId: String) throws {
        try checkNetwork()
        guard currentOffer?.rideId == rideId else { return }
        currentOffer = nil
        if var ride = world.rides[rideId], ride.status == .matching {
            try? ride.apply(.expired, actor: .system, at: now, note: "Declined by driver")
            world.sim[rideId] = nil
            world.rides[rideId] = ride
        }
        secondsSinceLastOffer = 0
        broadcastOffer()
        markDirty()
    }

    private func driverRide(_ rideId: String) throws -> (Ride, SimRideState) {
        try checkNetwork()
        let user = try requireUser()
        guard let ride = world.rides[rideId], ride.driver?.driverId == user.id, let sim = world.sim[rideId] else { throw AppError.permissionDenied }
        return (ride, sim)
    }

    func beginPickup(rideId: String) throws {
        var (ride, sim) = try driverRide(rideId)
        try ride.apply(.driverEnRoute, actor: .driver, at: now)
        sim.secondsInStatus = 0
        sim.progress = 0
        world.sim[rideId] = sim
        publish(ride: ride)
    }

    func confirmArrival(rideId: String) throws {
        var (ride, sim) = try driverRide(rideId)
        let distance = Geo.distanceMeters(sim.driverLocation ?? driverLocation, ride.pickup.coordinate)
        guard distance <= 300 else {
            throw AppError.conflict("You're \(Int(distance)) m from the pickup point. Arrive within 300 m to confirm.")
        }
        try ride.apply(.driverArrived, actor: .driver, at: now)
        sim.secondsInStatus = 0
        world.sim[rideId] = sim
        notifyStatusChange(ride)
        publish(ride: ride)
    }

    /// Developer panel: teleport the driver to the pickup point (when not auto-driving).
    func teleportDriverToPickup() {
        guard let ride = driverActiveRide(), var sim = world.sim[ride.id] else { return }
        sim.progress = 1
        sim.driverLocation = ride.pickup.coordinate
        driverLocation = ride.pickup.coordinate
        world.sim[ride.id] = sim
    }

    func verifyOTP(rideId: String, code: String) throws -> OTPVerificationResult {
        var (ride, sim) = try driverRide(rideId)
        guard ride.status == .driverArrived else { throw AppError.conflict("Confirm arrival before verifying the PIN.") }
        let result = sim.otp.verify(code, at: now)
        world.sim[rideId] = sim
        ride.events.append(RideLifecycleEvent(status: ride.status, actor: .driver, at: now, note: "PIN check: \(result == .verified ? "verified" : "failed")"))
        world.rides[rideId] = ride
        markDirty()
        return result
    }

    func startRide(rideId: String) throws {
        var (ride, sim) = try driverRide(rideId)
        guard sim.otp.isUsed else { throw AppError.conflict("Verify the passenger's PIN first.") }
        try ride.apply(.inProgress, actor: .driver, at: now)
        sim.progress = 0
        sim.secondsInStatus = 0
        world.sim[rideId] = sim
        notifyStatusChange(ride)
        publish(ride: ride)
    }

    func completeDriverRide(rideId: String) throws -> Ride {
        var (ride, sim) = try driverRide(rideId)
        guard ride.status == .inProgress else { throw AppError.conflict("The trip hasn't started.") }
        completeRideInternal(&ride, &sim)
        sim.secondsInStatus = 0
        world.sim[rideId] = sim
        if let profile = world.driverProfiles[ride.driver?.driverId ?? ""] {
            var updated = profile
            updated.completedTrips += 1
            world.driverProfiles[profile.id] = updated
        }
        notifyStatusChange(ride)
        publish(ride: ride)
        return ride
    }

    func confirmCash(rideId: String) throws {
        var (ride, _) = try driverRide(rideId)
        guard ride.status == .paymentPending, ride.paymentMethod == .cash else { throw AppError.conflict("No cash payment is pending.") }
        markPaid(&ride)
        notifyStatusChange(ride)
        publish(ride: ride)
    }

    func driverTrips() throws -> [Ride] {
        try checkNetwork()
        let user = try requireUser()
        return world.rides.values.filter { $0.driver?.driverId == user.id && $0.status.isTerminal }.sorted { $0.createdAt > $1.createdAt }
    }

    func earnings(range: EarningsRange, calendar: Calendar) throws -> EarningsReport {
        try checkNetwork()
        let user = try requireUser()
        let interval = range.interval(now: now, calendar: calendar)
        let trips = world.rides.values
            .filter { $0.driver?.driverId == user.id && $0.status == .paid }
            .compactMap { ride -> EarningsCalculator.Trip? in
                guard let completed = ride.completedAt else { return nil }
                return EarningsCalculator.Trip(rideId: ride.id, fare: ride.payableAmount, distanceMeters: (ride.finalFare ?? ride.estimatedFare).distanceMeters, completedAt: completed)
            }
        let calculator = EarningsCalculator(calendar: calendar)
        let summary = calculator.summary(trips, from: interval.start, to: interval.end)
        let rangeFraction: Double = range == .today ? 1.0 / 30 : range == .week ? 7.0 / 30 : 1
        return EarningsReport(gross: summary.gross, commission: summary.commission, net: summary.net, trips: summary.trips,
                              distanceMeters: summary.distanceMeters,
                              onlineSeconds: Int((world.driverOnlineSeconds[user.id] ?? 0) * rangeFraction),
                              rating: world.driverProfiles[user.id]?.rating ?? 5,
                              daily: calculator.daily(trips, from: interval.start, to: interval.end))
    }
}

// MARK: - Payments & wallet

extension DemoBackend {
    func walletSnapshot() throws -> WalletSnapshot {
        try checkNetwork()
        let user = try requireUser()
        let ledger = world.wallets[user.id] ?? WalletLedger()
        return WalletSnapshot(balance: ledger.balance, transactions: ledger.transactions.sorted { $0.createdAt > $1.createdAt })
    }

    func topUp(amount: Money, key: String) throws -> WalletSnapshot {
        try checkNetwork()
        let user = try requireUser()
        var ledger = world.wallets[user.id] ?? WalletLedger()
        try ledger.apply(WalletTransaction(id: "topup-\(key)", kind: .topUp, amount: amount, createdAt: now, reference: "Sandbox top-up"))
        world.wallets[user.id] = ledger
        markDirty(); saveIfNeeded()
        return try walletSnapshot()
    }

    /// Sandbox payment. The outcome is decided here (the "server"), never by the caller.
    func pay(rideId: String, method: PaymentMethod, key: String) throws -> PaymentOutcome {
        try checkNetwork()
        let user = try requireUser()
        if let previous = world.paymentResults[key] {
            return previous == "SUCCEEDED" ? .succeeded : .failed(reason: previous)
        }
        guard var ride = world.rides[rideId], ride.passengerId == user.id else { throw AppError.permissionDenied }
        let payable = ride.payableAmount
        let isDue = ride.status == .paymentPending || (ride.status == .cancelled && ride.paymentStatus == .pending)
        guard isDue, payable > .zero else { throw AppError.conflict("Nothing to pay for this ride.") }

        var failure: String?
        switch method {
        case .wallet:
            var ledger = world.wallets[user.id] ?? WalletLedger()
            do {
                try ledger.apply(WalletTransaction(id: "pay-\(key)", kind: .ridePayment, amount: Money(minorUnits: -payable.minorUnits), createdAt: now, reference: rideId))
                world.wallets[user.id] = ledger
            } catch {
                failure = AppError.from(error).errorDescription
            }
        case .upi, .card:
            if settings.simulatePaymentFailure { failure = "Sandbox: payment declined (simulated failure)." }
        case .cash:
            break // simulated driver confirms collection immediately in passenger demo
        }

        if let failure {
            world.paymentResults[key] = failure
            ride.paymentStatus = .failed
            publish(ride: ride)
            return .failed(reason: failure)
        }
        world.paymentResults[key] = "SUCCEEDED"
        ride.paymentMethod = method
        markPaid(&ride)
        notifyStatusChange(ride)
        publish(ride: ride)
        return .succeeded
    }

    func receipt(rideId: String) throws -> RideReceipt {
        let user = try requireUser()
        guard let ride = world.rides[rideId], ride.passengerId == user.id || ride.driver?.driverId == user.id else { throw AppError.permissionDenied }
        guard ride.status == .paid || (ride.status == .cancelled && ride.paymentStatus == .succeeded) else {
            throw AppError.conflict("A receipt is available once the ride is paid.")
        }
        return RideReceipt(receiptNumber: "RS-\(ride.id.uppercased().suffix(10))", ride: ride, issuedAt: ride.completedAt ?? now)
    }
}

// MARK: - Messaging & account data

extension DemoBackend {
    func send(rideId: String, text: String, clientId: String) throws {
        try checkNetwork()
        let user = try requireUser()
        let clean = try Validator.chatMessage(text)
        guard let ride = world.rides[rideId], ride.passengerId == user.id || ride.driver?.driverId == user.id else { throw AppError.permissionDenied }
        guard ride.status.allowsMessaging else { throw AppError.conflict("Chat is closed for this ride.") }
        if world.messages[rideId]?.contains(where: { $0.id == clientId }) == true { return } // idempotent retry
        world.messages[rideId, default: []].append(ChatMessage(id: clientId, rideId: rideId, senderId: user.id, text: clean, sentAt: now, delivery: .sent))
        broadcastMessages(rideId)
        markDirty()
    }

    func markRead(rideId: String, ids: [String]) {
        guard let uid = world.currentUserId, var list = world.messages[rideId] else { return }
        for index in list.indices where ids.contains(list[index].id) && list[index].senderId != uid { list[index].delivery = .read }
        world.messages[rideId] = list
        broadcastMessages(rideId)
    }

    func savedPlacesList() throws -> [SavedPlace] {
        let user = try requireUser()
        return world.savedPlaces[user.id] ?? []
    }

    func save(place: SavedPlace) throws {
        let user = try requireUser()
        var list = world.savedPlaces[user.id] ?? []
        if place.kind != .other { list.removeAll { $0.kind == place.kind } }
        list.removeAll { $0.id == place.id }
        list.append(place)
        world.savedPlaces[user.id] = list
        markDirty(); saveIfNeeded()
    }

    func removeSavedPlace(id: String) throws {
        let user = try requireUser()
        world.savedPlaces[user.id]?.removeAll { $0.id == id }
        markDirty(); saveIfNeeded()
    }

    func markNotificationRead(id: String) throws {
        let user = try requireUser()
        guard let index = world.notifications[user.id]?.firstIndex(where: { $0.id == id }) else { return }
        world.notifications[user.id]?[index].isRead = true
        let list = currentNotifications()
        notificationObservers.values.forEach { $0.yield(list) }
    }

    func createTicket(_ draft: SupportTicketDraft) throws -> String {
        try checkNetwork()
        _ = try requireUser()
        let trimmed = draft.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { throw AppError.validation("Please describe the issue in at least 10 characters.") }
        let id = nextId("ticket")
        world.supportTickets.append(id)
        markDirty(); saveIfNeeded()
        return id
    }
}
