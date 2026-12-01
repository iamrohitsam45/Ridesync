#if canImport(FirebaseAuth) && canImport(FirebaseFirestore) && canImport(FirebaseFunctions) && canImport(FirebaseDatabase) && canImport(FirebaseStorage)
import FirebaseAuth
import FirebaseDatabase
import FirebaseFirestore
import FirebaseFunctions
import FirebaseStorage
import Foundation
import RideSyncKit

private let authRefreshNotification = Notification.Name("RideSyncAuthRefresh")

// MARK: - Auth

struct FirebaseAuthRepository: AuthRepository {
    let functions = FunctionsClient()

    func authStates() -> AsyncStream<AuthState> {
        AsyncStream { continuation in
            let handle = Auth.auth().addStateDidChangeListener { _, user in
                Task { continuation.yield(await Self.state(for: user)) }
            }
            let refresh = Task {
                for await _ in NotificationCenter.default.notifications(named: authRefreshNotification) {
                    continuation.yield(await Self.state(for: Auth.auth().currentUser))
                }
            }
            continuation.onTermination = { _ in
                Auth.auth().removeStateDidChangeListener(handle)
                refresh.cancel()
            }
        }
    }

    static func state(for user: User?) async -> AuthState {
        guard let user else { return .signedOut }
        let usesPassword = user.providerData.contains { $0.providerID == "password" }
        if usesPassword && !user.isEmailVerified { return .needsEmailVerification(email: user.email ?? "") }
        do {
            let snapshot = try await Firestore.firestore().collection("users").document(user.uid).getDocument()
            guard snapshot.exists else { return .needsProfile(uid: user.uid, email: user.email, suggestedName: user.displayName) }
            let d = FirebaseHelpers.data(snapshot)
            let contacts = (d["trustedContacts"] as? [[String: Any]] ?? []).compactMap { c -> TrustedContact? in
                guard let name = c["name"] as? String, let phone = c["phone"] as? String else { return nil }
                return TrustedContact(id: c["id"] as? String ?? UUID().uuidString, name: name, phone: phone)
            }
            return .signedIn(UserProfile(id: user.uid, fullName: d["fullName"] as? String ?? (user.displayName ?? ""), email: user.email ?? "",
                                         phone: d["phone"] as? String, role: UserRole(rawValue: d["role"] as? String ?? "") ?? .passenger,
                                         isEmailVerified: user.isEmailVerified || !usesPassword, acceptedTermsAt: d["acceptedTermsAt"] as? Date,
                                         rating: FirestoreMapper.number(d["rating"]) ?? 5, trustedContacts: contacts,
                                         createdAt: d["createdAt"] as? Date ?? Date()))
        } catch {
            Log.auth.error("Profile load failed: \(error.localizedDescription, privacy: .public)")
            return .needsProfile(uid: user.uid, email: user.email, suggestedName: user.displayName)
        }
    }

    private func refresh() { NotificationCenter.default.post(name: authRefreshNotification, object: nil) }

    private func wrap<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch { throw Self.mapAuthError(error) }
    }

    static func mapAuthError(_ error: Error) -> AppError {
        if let app = error as? AppError { return app }
        let ns = error as NSError
        // FirebaseAuth 11 exposes AuthErrorCode as an Int-backed enum in the "FIRAuthErrorDomain" domain.
        guard ns.domain == "FIRAuthErrorDomain", let code = AuthErrorCode(rawValue: ns.code) else { return FunctionsClient.map(error) }
        switch code {
        case .wrongPassword, .invalidCredential, .userNotFound, .invalidEmail: return .validation("Incorrect email or password.")
        case .emailAlreadyInUse: return .conflict("An account with this email already exists.")
        case .weakPassword: return .validation(ValidationError.weakPassword.description)
        case .networkError: return .network
        case .tooManyRequests: return .rateLimited
        case .invalidVerificationCode: return .validation("That code is incorrect.")
        case .requiresRecentLogin: return .unauthenticated
        default: return .server(ns.localizedDescription)
        }
    }

    func signIn(email: String, password: String) async throws {
        try Validator.email(email)
        _ = try await wrap { try await Auth.auth().signIn(withEmail: email.trimmingCharacters(in: .whitespaces), password: password) }
    }

    func register(fullName: String, email: String, password: String) async throws {
        try Validator.name(fullName)
        try Validator.email(email)
        try Validator.password(password)
        try await wrap {
            let result = try await Auth.auth().createUser(withEmail: email.trimmingCharacters(in: .whitespaces), password: password)
            let change = result.user.createProfileChangeRequest()
            change.displayName = fullName
            try await change.commitChanges()
            try await result.user.sendEmailVerification()
        }
        refresh()
    }

    func sendPasswordReset(email: String) async throws {
        try Validator.email(email)
        try await wrap { try await Auth.auth().sendPasswordReset(withEmail: email) }
    }

    func sendEmailVerification() async throws {
        guard let user = Auth.auth().currentUser else { throw AppError.unauthenticated }
        try await wrap { try await user.sendEmailVerification() }
    }

    func refreshEmailVerification() async throws -> Bool {
        guard let user = Auth.auth().currentUser else { throw AppError.unauthenticated }
        try await wrap { try await user.reload() }
        refresh()
        return Auth.auth().currentUser?.isEmailVerified ?? false
    }

    func completeProfile(fullName: String, phone: String, role: UserRole) async throws {
        guard role != .admin else { throw AppError.permissionDenied }
        let e164 = try Validator.normalizedIndianPhone(phone)
        _ = try await functions.call("initializeUserProfile", ["fullName": fullName, "role": role.rawValue, "phone": e164, "acceptedTerms": true])
        _ = try await Auth.auth().currentUser?.getIDTokenResult(forcingRefresh: true) // pick up the role claim
        refresh()
    }

    func startPhoneSignIn(phoneE164: String) async throws -> String {
        let phone = try Validator.normalizedIndianPhone(phoneE164)
        return try await wrap { try await PhoneAuthProvider.provider().verifyPhoneNumber(phone, uiDelegate: nil) }
    }

    func confirmPhoneSignIn(verificationID: String, code: String) async throws {
        let credential = PhoneAuthProvider.provider().credential(withVerificationID: verificationID, verificationCode: code)
        _ = try await wrap { try await Auth.auth().signIn(with: credential) }
    }

    func signInWithApple(idToken: String, rawNonce: String, fullName: PersonNameComponents?) async throws {
        let credential = OAuthProvider.appleCredential(withIDToken: idToken, rawNonce: rawNonce, fullName: fullName)
        _ = try await wrap { try await Auth.auth().signIn(with: credential) }
    }

    func updateTrustedContacts(_ contacts: [TrustedContact]) async throws {
        let uid = try FirebaseHelpers.uid()
        let payload = contacts.prefix(5).map { ["id": $0.id, "name": $0.name, "phone": $0.phone] }
        try await wrap { try await Firestore.firestore().collection("users").document(uid).updateData(["trustedContacts": payload]) }
        refresh()
    }

    func signOut() async throws {
        try Auth.auth().signOut()
    }

    func deleteAccount() async throws {
        _ = try await functions.call("deleteUserAccount", ["confirm": true])
        try? Auth.auth().signOut()
    }

    func signInDemo(role: UserRole) async throws {
        throw AppError.unsupported("Demo accounts are only available in Demo mode.")
    }
}

// MARK: - Rides (passenger)

struct FirebaseRideRepository: RideRepository {
    let functions = FunctionsClient()
    private var db: Firestore { Firestore.firestore() }

    func nearbyVehicles(around point: RideSyncKit.GeoPoint, category: RideCategory?) -> AsyncStream<[VehiclePosition]> {
        let functions = self.functions
        return AsyncStream { continuation in
            let task = Task {
                while !Task.isCancelled {
                    var payload: [String: Any] = ["lat": point.latitude, "lng": point.longitude]
                    if let category { payload["category"] = category.rawValue }
                    if let result = try? await functions.call("findNearbyDrivers", payload) {
                        let vehicles = (result["vehicles"] as? [[String: Any]] ?? []).enumerated().compactMap { index, v -> VehiclePosition? in
                            guard let lat = FirestoreMapper.number(v["lat"]), let lng = FirestoreMapper.number(v["lng"]),
                                  let category = RideCategory(rawValue: v["category"] as? String ?? "") else { return nil }
                            return VehiclePosition(id: "nearby-\(index)", coordinate: RideSyncKit.GeoPoint(latitude: lat, longitude: lng),
                                                   heading: FirestoreMapper.number(v["heading"]) ?? 0, category: category)
                        }
                        continuation.yield(vehicles)
                    }
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func estimateFares(pickup: Place, destination: Place, route: PlannedRoute, promoCode: String?) async throws -> FareQuote {
        var payload: [String: Any] = ["pickup": FirestoreMapper.placeDictionary(pickup), "destination": FirestoreMapper.placeDictionary(destination),
                                      "distanceMeters": route.distanceMeters, "durationSeconds": route.durationSeconds]
        if let promoCode { payload["promoCode"] = promoCode }
        let result = try await functions.call("estimateRideFare", payload)
        let estimates = (result["estimates"] as? [[String: Any]] ?? []).compactMap(FirestoreMapper.fare).sorted { $0.total < $1.total }
        return FareQuote(estimates: estimates, promoCode: result["promoApplied"] as? String, quotedAt: Date())
    }

    func validatePromo(code: String) async throws -> Promotion {
        let result = try await functions.call("validatePromoCode", ["code": code])
        guard let p = result["promo"] as? [String: Any], let promoCode = p["code"] as? String else { throw AppError.notFound("Promo code is invalid.") }
        if p["type"] as? String == "percentage" {
            return .percentage(code: promoCode, basisPoints: FirestoreMapper.int64(p["basisPoints"]) ?? 0, maxDiscount: .paise(FirestoreMapper.int64(p["maxDiscount"]) ?? 0))
        }
        return .flat(code: promoCode, amount: .paise(FirestoreMapper.int64(p["amount"]) ?? 0))
    }

    func requestRide(_ draft: RideRequestDraft) async throws -> Ride {
        var payload: [String: Any] = [
            "pickup": FirestoreMapper.placeDictionary(draft.pickup), "destination": FirestoreMapper.placeDictionary(draft.destination),
            "distanceMeters": draft.route.distanceMeters, "durationSeconds": draft.route.durationSeconds,
            "category": draft.category.rawValue, "paymentMethod": draft.paymentMethod.rawValue, "idempotencyKey": draft.idempotencyKey.lowercased()
        ]
        if let promo = draft.promoCode { payload["promoCode"] = promo }
        let result = try await functions.call("createRideRequest", payload)
        guard let rideId = result["rideId"] as? String else { throw AppError.server("Booking failed.") }
        return try await FirebaseHelpers.fetchRide(rideId)
    }

    func observeRide(id: String) -> AsyncThrowingStream<Ride, Error> {
        AsyncThrowingStream { continuation in
            let listener = Firestore.firestore().collection("rides").document(id).addSnapshotListener { snapshot, error in
                if let error { continuation.finish(throwing: FunctionsClient.map(error)); return }
                guard let snapshot, snapshot.exists else { return }
                if let ride = try? FirebaseHelpers.ride(snapshot) { continuation.yield(ride) }
            }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    func observeDriverLocation(rideId: String) -> AsyncStream<DriverLocationUpdate> {
        AsyncStream { continuation in
            let ref = Database.database().reference(withPath: "rideTracking/\(rideId)/location")
            let handle = ref.observe(.value) { snapshot in
                guard let v = snapshot.value as? [String: Any], let lat = FirestoreMapper.number(v["lat"]), let lng = FirestoreMapper.number(v["lng"]) else { return }
                continuation.yield(DriverLocationUpdate(coordinate: RideSyncKit.GeoPoint(latitude: lat, longitude: lng), heading: FirestoreMapper.number(v["heading"]) ?? 0,
                                                        etaSeconds: (v["etaSeconds"] as? Int), remainingMeters: nil,
                                                        updatedAt: FirestoreMapper.millis(v["updatedAt"]) ?? Date()))
            }
            continuation.onTermination = { _ in ref.removeObserver(withHandle: handle) }
        }
    }

    func activeRide() async throws -> Ride? {
        let uid = try FirebaseHelpers.uid()
        do {
            let snapshot = try await db.collection("rides").whereField("participants", arrayContains: uid)
                .order(by: "createdAt", descending: true).limit(to: 5).getDocuments()
            return snapshot.documents.compactMap { try? FirebaseHelpers.ride($0) }
                .first { $0.passengerId == uid && ($0.status.isActive || $0.status == .paymentPending) }
        } catch { throw FunctionsClient.map(error) }
    }

    func rideOTP(rideId: String) async throws -> String {
        do {
            let snapshot = try await db.collection("rides").document(rideId).collection("private").document("otp").getDocument()
            guard let code = snapshot.data()?["code"] as? String else { throw AppError.notFound("PIN not issued yet.") }
            return code
        } catch let error as AppError { throw error } catch { throw FunctionsClient.map(error) }
    }

    func cancelRide(id: String, reason: String?) async throws -> Money {
        var payload: [String: Any] = ["rideId": id]
        if let reason { payload["reason"] = reason }
        let result = try await functions.call("cancelRide", payload)
        return Money(minorUnits: FirestoreMapper.int64(result["cancellationFee"]) ?? 0)
    }

    func rateDriver(_ rating: DriverRating) async throws {
        var payload: [String: Any] = ["rideId": rating.rideId, "stars": rating.stars, "tags": rating.tags]
        if let comment = rating.comment, !comment.isEmpty { payload["comment"] = comment }
        _ = try await functions.call("submitDriverRating", payload)
    }

    func rideHistory() async throws -> [Ride] {
        let uid = try FirebaseHelpers.uid()
        do {
            let snapshot = try await db.collection("rides").whereField("participants", arrayContains: uid)
                .order(by: "createdAt", descending: true).limit(to: 50).getDocuments()
            return snapshot.documents.compactMap { try? FirebaseHelpers.ride($0) }.filter { $0.status.isTerminal || $0.status == .paymentPending }
        } catch { throw FunctionsClient.map(error) }
    }
}

// MARK: - Driver

/// Mutable driver session info shared across calls (category/verification for location records, active ride for tracking).
actor DriverSessionState {
    var category: RideCategory = .mini
    var verified = false
    var rating = 5.0
    var activeRideId: String?
    func update(category: RideCategory, verified: Bool, rating: Double) { self.category = category; self.verified = verified; self.rating = rating }
    func setActiveRide(_ id: String?) { activeRideId = id }
}

struct FirebaseDriverRepository: DriverRepository {
    let functions = FunctionsClient()
    let session = DriverSessionState()
    private var db: Firestore { Firestore.firestore() }

    func driverProfile() async throws -> DriverProfile? {
        let uid = try FirebaseHelpers.uid()
        do {
            let driver = try await db.collection("drivers").document(uid).getDocument()
            guard driver.exists else { return nil }
            let d = FirebaseHelpers.data(driver)
            var vehicle: Vehicle?
            let vehicleDoc = try await db.collection("vehicles").document(uid).getDocument()
            if vehicleDoc.exists {
                let v = FirebaseHelpers.data(vehicleDoc)
                vehicle = Vehicle(id: uid, make: v["make"] as? String ?? "", model: v["model"] as? String ?? "", color: v["color"] as? String ?? "",
                                  registrationNumber: v["registrationNumber"] as? String ?? "", category: RideCategory(rawValue: v["category"] as? String ?? "") ?? .mini,
                                  year: v["year"] as? Int ?? 2020)
            }
            let status = DriverVerificationStatus(rawValue: d["verificationStatus"] as? String ?? "") ?? .notSubmitted
            let rating = FirestoreMapper.number(d["rating"]) ?? 5
            await session.update(category: vehicle?.category ?? .mini, verified: status == .verified, rating: rating)
            return DriverProfile(id: uid, fullName: d["fullName"] as? String ?? "", phone: d["phone"] as? String ?? "", licenseNumber: d["licenseNumber"] as? String ?? "",
                                 verificationStatus: status, vehicle: vehicle, rating: rating, completedTrips: d["completedTrips"] as? Int ?? 0,
                                 uploadedDocuments: d["uploadedDocuments"] as? [String] ?? [])
        } catch { throw FunctionsClient.map(error) }
    }

    func registerDriver(fullName: String, phone: String, licenseNumber: String) async throws -> DriverProfile {
        _ = try await functions.call("registerDriver", ["fullName": fullName, "phone": try Validator.normalizedIndianPhone(phone), "licenseNumber": licenseNumber.uppercased()])
        guard let profile = try await driverProfile() else { throw AppError.server("Registration failed.") }
        return profile
    }

    func registerVehicle(_ vehicle: Vehicle) async throws -> DriverProfile {
        _ = try await functions.call("registerVehicle", ["make": vehicle.make, "model": vehicle.model, "color": vehicle.color,
                                                          "registrationNumber": try Validator.normalizedRegistration(vehicle.registrationNumber),
                                                          "category": vehicle.category.rawValue, "year": vehicle.year])
        guard let profile = try await driverProfile() else { throw AppError.server("Vehicle registration failed.") }
        return profile
    }

    func uploadDocument(name: String, data: Data) async throws {
        let uid = try FirebaseHelpers.uid()
        guard data.count < 10 * 1024 * 1024 else { throw AppError.validation("Documents must be under 10 MB.") }
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let safeName = name.lowercased().replacingOccurrences(of: " ", with: "-")
        _ = try await Storage.storage().reference(withPath: "driverDocuments/\(uid)/\(safeName).jpg").putDataAsync(data, metadata: metadata)
    }

    func setAvailability(online: Bool, location: RideSyncKit.GeoPoint?) async throws {
        let uid = try FirebaseHelpers.uid()
        let locationRef = Database.database().reference(withPath: "driverLocations/\(uid)")
        let presenceRef = Database.database().reference(withPath: "driverPresence/\(uid)")
        if online {
            _ = try await driverProfile()
            guard await session.verified else { throw AppError.conflict("Your driver account must be verified before going online.") }
            guard let location else { throw AppError.validation("Waiting for a GPS fix before going online.") }
            let record: [String: Any] = [
                "lat": location.latitude, "lng": location.longitude, "geohash": FirebaseHelpers.geohash(location), "heading": 0, "speed": 0,
                "accuracy": 10, "category": await session.category.rawValue, "online": true, "available": true, "verified": true,
                "rating": await session.rating, "updatedAt": ServerValue.timestamp()
            ]
            try await locationRef.onDisconnectRemoveValue()
            try await locationRef.setValue(record)
            try await presenceRef.onDisconnectRemoveValue()
            try await presenceRef.setValue(["online": true, "lastSeen": ServerValue.timestamp()])
        } else {
            try await locationRef.removeValue()
            try await presenceRef.removeValue()
        }
    }

    func publishLocation(_ location: RideSyncKit.GeoPoint, heading: Double, speed: Double, accuracy: Double) async throws {
        let uid = try FirebaseHelpers.uid()
        let normalizedHeading = heading >= 0 ? heading.truncatingRemainder(dividingBy: 360) : 0
        let update: [String: Any] = ["lat": location.latitude, "lng": location.longitude, "geohash": FirebaseHelpers.geohash(location),
                                     "heading": normalizedHeading, "speed": min(max(speed, 0), 59), "accuracy": max(accuracy, 0),
                                     "updatedAt": ServerValue.timestamp()]
        try await Database.database().reference(withPath: "driverLocations/\(uid)").updateChildValues(update)
        if let rideId = await session.activeRideId {
            try await Database.database().reference(withPath: "rideTracking/\(rideId)/location").setValue([
                "lat": location.latitude, "lng": location.longitude, "heading": normalizedHeading, "speed": min(max(speed, 0), 59),
                "updatedAt": ServerValue.timestamp()
            ])
        }
    }

    func incomingOffers() -> AsyncStream<RideOffer?> {
        AsyncStream { continuation in
            guard let uid = Auth.auth().currentUser?.uid else { continuation.finish(); return }
            let listener = Firestore.firestore().collectionGroup("offers")
                .whereField("driverId", isEqualTo: uid).whereField("status", isEqualTo: "PENDING")
                .order(by: "expiresAtMs", descending: true).limit(to: 1)
                .addSnapshotListener { snapshot, _ in
                    let offer = snapshot?.documents.compactMap { FirestoreMapper.offer(data: FirebaseHelpers.data($0)) }.first { $0.expiresAt > Date() }
                    continuation.yield(offer)
                }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    func accept(offer: RideOffer) async throws -> Ride {
        _ = try await functions.call("acceptRideRequest", ["rideId": offer.rideId])
        await session.setActiveRide(offer.rideId)
        return try await FirebaseHelpers.fetchRide(offer.rideId)
    }

    func reject(offer: RideOffer) async throws { _ = try await functions.call("rejectRideRequest", ["rideId": offer.rideId]) }

    func observeActiveRide() -> AsyncStream<Ride?> {
        let session = self.session
        return AsyncStream { continuation in
            guard let uid = Auth.auth().currentUser?.uid else { continuation.yield(nil); continuation.finish(); return }
            let listener = Firestore.firestore().collection("rides").whereField("driverId", isEqualTo: uid)
                .order(by: "createdAt", descending: true).limit(to: 3)
                .addSnapshotListener { snapshot, _ in
                    let ride = snapshot?.documents.compactMap { try? FirebaseHelpers.ride($0) }
                        .first { $0.status.isActive || $0.status == .completed || $0.status == .paymentPending }
                    Task { await session.setActiveRide(ride?.status.isActive == true ? ride?.id : nil) }
                    continuation.yield(ride)
                }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    func beginPickup(rideId: String) async throws { _ = try await functions.call("beginPickup", ["rideId": rideId]) }
    func confirmArrival(rideId: String) async throws { _ = try await functions.call("confirmDriverArrival", ["rideId": rideId]) }

    func verifyOTP(rideId: String, code: String) async throws -> OTPVerificationResult {
        let result = try await functions.call("verifyRideOTP", ["rideId": rideId, "code": code])
        switch result["status"] as? String {
        case "verified": return .verified
        case "incorrect": return .incorrect(remainingAttempts: result["remainingAttempts"] as? Int ?? 0)
        case "locked": return .locked
        case "expired": return .expired
        default: return .alreadyUsed
        }
    }

    func startRide(rideId: String) async throws { _ = try await functions.call("startRide", ["rideId": rideId]) }

    func completeRide(rideId: String) async throws -> Ride {
        _ = try await functions.call("completeRide", ["rideId": rideId])
        await session.setActiveRide(nil)
        return try await FirebaseHelpers.fetchRide(rideId)
    }

    func confirmCashCollected(rideId: String) async throws {
        let uid = try FirebaseHelpers.uid()
        let snapshot = try await db.collection("payments").whereField("rideId", isEqualTo: rideId).whereField("driverId", isEqualTo: uid)
            .whereField("method", isEqualTo: "CASH").limit(to: 1).getDocuments()
        guard let payment = snapshot.documents.first else { throw AppError.conflict("The passenger hasn't chosen cash payment yet.") }
        _ = try await functions.call("confirmSandboxPayment", ["paymentId": payment.documentID])
    }

    func cancelRide(rideId: String, reason: String?) async throws {
        var payload: [String: Any] = ["rideId": rideId]
        if let reason { payload["reason"] = reason }
        _ = try await functions.call("cancelRide", payload)
        await session.setActiveRide(nil)
    }

    func tripHistory() async throws -> [Ride] {
        let uid = try FirebaseHelpers.uid()
        do {
            let snapshot = try await db.collection("rides").whereField("driverId", isEqualTo: uid)
                .order(by: "createdAt", descending: true).limit(to: 50).getDocuments()
            return snapshot.documents.compactMap { try? FirebaseHelpers.ride($0) }.filter(\.status.isTerminal)
        } catch { throw FunctionsClient.map(error) }
    }

    func earnings(in range: EarningsRange) async throws -> EarningsReport {
        let interval = range.interval()
        let result = try await functions.call("calculateDriverEarnings", ["fromMs": Int64(interval.start.timeIntervalSince1970 * 1000),
                                                                           "toMs": Int64(interval.end.timeIntervalSince1970 * 1000)])
        let s = result["summary"] as? [String: Any] ?? [:]
        func money(_ key: String) -> Money { Money(minorUnits: FirestoreMapper.int64(s[key]) ?? 0) }
        // Server totals are authoritative; the daily chart is derived client-side from the same paid trips for display only.
        let trips = (try? await tripHistory()) ?? []
        let chartTrips = trips.filter { $0.status == .paid }.compactMap { ride -> EarningsCalculator.Trip? in
            guard let completed = ride.completedAt else { return nil }
            return EarningsCalculator.Trip(rideId: ride.id, fare: ride.payableAmount, distanceMeters: ride.finalFare?.distanceMeters ?? 0, completedAt: completed)
        }
        return EarningsReport(gross: money("gross"), commission: money("commission"), net: money("net"), trips: s["trips"] as? Int ?? 0,
                              distanceMeters: s["distanceMeters"] as? Int ?? 0, onlineSeconds: 0, rating: FirestoreMapper.number(result["rating"]) ?? 5,
                              daily: EarningsCalculator().daily(chartTrips, from: interval.start, to: interval.end))
    }
}

// MARK: - Payments

struct FirebasePaymentRepository: PaymentRepository {
    let functions = FunctionsClient()

    func wallet() async throws -> WalletSnapshot {
        let uid = try FirebaseHelpers.uid()
        do {
            let ref = Firestore.firestore().collection("wallets").document(uid)
            let wallet = try await ref.getDocument()
            let txs = try await ref.collection("transactions").order(by: "createdAt", descending: true).limit(to: 50).getDocuments()
            let transactions = txs.documents.compactMap { doc -> WalletTransaction? in
                let d = FirebaseHelpers.data(doc)
                guard let kind = WalletTransaction.Kind(rawValue: d["kind"] as? String ?? ""), let amount = FirestoreMapper.int64(d["amount"]) else { return nil }
                return WalletTransaction(id: doc.documentID, kind: kind, amount: Money(minorUnits: amount), createdAt: d["createdAt"] as? Date ?? Date(), reference: d["reference"] as? String)
            }
            return WalletSnapshot(balance: Money(minorUnits: FirestoreMapper.int64(wallet.data()?["balance"]) ?? 0), transactions: transactions)
        } catch { throw FunctionsClient.map(error) }
    }

    func topUp(amount: Money, idempotencyKey: String) async throws -> WalletSnapshot {
        _ = try await functions.call("topUpWallet", ["amount": amount.minorUnits, "idempotencyKey": idempotencyKey.lowercased()])
        return try await wallet()
    }

    func pay(rideId: String, method: PaymentMethod, idempotencyKey: String) async throws -> PaymentOutcome {
        let created = try await functions.call("createSandboxPayment", ["rideId": rideId, "method": method.rawValue, "idempotencyKey": idempotencyKey.lowercased()])
        guard let paymentId = created["paymentId"] as? String else { throw AppError.server("Payment could not be created.") }
        if method == .cash { return .awaitingCashConfirmation }
        let confirmed = try await functions.call("confirmSandboxPayment", ["paymentId": paymentId])
        if confirmed["status"] as? String == "SUCCEEDED" { return .succeeded }
        return .failed(reason: confirmed["failureReason"] as? String ?? "Payment failed.")
    }

    func receipt(rideId: String) async throws -> RideReceipt {
        let result = try await functions.call("generateRideReceipt", ["rideId": rideId])
        let ride = try await FirebaseHelpers.fetchRide(rideId)
        return RideReceipt(receiptNumber: result["receiptNumber"] as? String ?? "RS-\(rideId.prefix(8).uppercased())", ride: ride, issuedAt: ride.completedAt ?? Date())
    }
}

// MARK: - Messaging

struct FirebaseMessagingRepository: MessagingRepository {
    func messages(rideId: String) -> AsyncStream<[ChatMessage]> {
        AsyncStream { continuation in
            let uid = Auth.auth().currentUser?.uid ?? ""
            let listener = Firestore.firestore().collection("rides").document(rideId).collection("messages")
                .order(by: "sentAt", descending: true).limit(to: 50)
                .addSnapshotListener(includeMetadataChanges: true) { snapshot, _ in
                    guard let snapshot else { return }
                    let list = snapshot.documents.reversed().compactMap { doc -> ChatMessage? in
                        guard var message = FirestoreMapper.message(id: doc.documentID, rideId: rideId, data: FirebaseHelpers.data(doc), currentUserId: uid) else { return nil }
                        if doc.metadata.hasPendingWrites { message.delivery = .sending }
                        return message
                    }
                    continuation.yield(Array(list))
                }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    func send(rideId: String, text: String, clientId: String) async throws {
        let uid = try FirebaseHelpers.uid()
        let clean = try Validator.chatMessage(text)
        let ref = Firestore.firestore().collection("rides").document(rideId).collection("messages").document(clientId)
        do {
            try await ref.setData(["senderId": uid, "text": clean, "sentAt": FieldValue.serverTimestamp(), "clientId": clientId])
        } catch {
            // A retry of an already-delivered message is an update, which rules deny — treat existing doc as success.
            if (try? await ref.getDocument().exists) == true { return }
            throw FunctionsClient.map(error)
        }
    }

    func markRead(rideId: String, messageIds: [String]) async throws {
        guard !messageIds.isEmpty else { return }
        let batch = Firestore.firestore().batch()
        let collection = Firestore.firestore().collection("rides").document(rideId).collection("messages")
        for id in messageIds.prefix(400) { batch.updateData(["readAt": FieldValue.serverTimestamp()], forDocument: collection.document(id)) }
        try await batch.commit()
    }

    func setTyping(rideId: String, isTyping: Bool) async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        let ref = Database.database().reference(withPath: "rideTyping/\(rideId)/\(uid)")
        if isTyping {
            try? await ref.onDisconnectRemoveValue()
            try? await ref.setValue(true)
        } else {
            try? await ref.removeValue()
        }
    }

    func counterpartTyping(rideId: String) -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let uid = Auth.auth().currentUser?.uid ?? ""
            let ref = Database.database().reference(withPath: "rideTyping/\(rideId)")
            let handle = ref.observe(.value) { snapshot in
                let typing = (snapshot.value as? [String: Bool] ?? [:]).contains { $0.key != uid && $0.value }
                continuation.yield(typing)
            }
            continuation.onTermination = { _ in ref.removeObserver(withHandle: handle) }
        }
    }
}

// MARK: - Account data

struct FirebaseAccountDataRepository: AccountDataRepository {
    let functions = FunctionsClient()

    func savedPlaces() async throws -> [SavedPlace] {
        let uid = try FirebaseHelpers.uid()
        let snapshot = try await Firestore.firestore().collection("savedPlaces").document(uid).collection("places").getDocuments()
        return snapshot.documents.compactMap { doc in
            let d = FirebaseHelpers.data(doc)
            guard let place = FirestoreMapper.place(d) else { return nil }
            return SavedPlace(kind: SavedPlaceKind(rawValue: d["kind"] as? String ?? "") ?? .other,
                              place: Place(id: doc.documentID, name: place.name, address: place.address, coordinate: place.coordinate))
        }
    }

    func save(place: SavedPlace) async throws {
        let uid = try FirebaseHelpers.uid()
        var data = FirestoreMapper.placeDictionary(place.place)
        data["kind"] = place.kind.rawValue
        data["updatedAt"] = FieldValue.serverTimestamp()
        let id = place.kind == .other ? place.place.id : place.kind.rawValue
        try await Firestore.firestore().collection("savedPlaces").document(uid).collection("places").document(id).setData(data)
    }

    func removeSavedPlace(id: String) async throws {
        let uid = try FirebaseHelpers.uid()
        try await Firestore.firestore().collection("savedPlaces").document(uid).collection("places").document(id).delete()
    }

    func notifications() -> AsyncStream<[AppNotification]> {
        AsyncStream { continuation in
            guard let uid = Auth.auth().currentUser?.uid else { continuation.finish(); return }
            let listener = Firestore.firestore().collection("notifications").document(uid).collection("items")
                .order(by: "createdAt", descending: true).limit(to: 50)
                .addSnapshotListener { snapshot, _ in
                    let items = snapshot?.documents.map { doc -> AppNotification in
                        let d = FirebaseHelpers.data(doc)
                        return AppNotification(id: doc.documentID, title: d["title"] as? String ?? "", body: d["body"] as? String ?? "",
                                               createdAt: d["createdAt"] as? Date ?? Date(), isRead: d["read"] as? Bool ?? false)
                    } ?? []
                    continuation.yield(items)
                }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    func markNotificationRead(id: String) async throws {
        let uid = try FirebaseHelpers.uid()
        try await Firestore.firestore().collection("notifications").document(uid).collection("items").document(id).updateData(["read": true])
    }

    func createSupportTicket(_ draft: SupportTicketDraft) async throws -> String {
        var payload: [String: Any] = ["category": draft.category.rawValue, "message": draft.message]
        if let rideId = draft.rideId { payload["rideId"] = rideId }
        let result = try await functions.call("createSupportTicket", payload)
        return result["ticketId"] as? String ?? ""
    }
}
#endif
