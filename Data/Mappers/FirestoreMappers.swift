import Foundation
import RideSyncKit

/// Maps Firestore/Functions dictionaries (with Timestamps already converted to Date) into domain entities.
/// Foundation-only so it is unit-tested without the Firebase SDK.
enum FirestoreMapper {
    enum MappingError: Error, Equatable { case missing(String) }

    static func ride(id: String, data d: [String: Any]) throws -> Ride {
        guard let passengerId = d["passengerId"] as? String else { throw MappingError.missing("passengerId") }
        guard let categoryRaw = d["category"] as? String, let category = RideCategory(rawValue: categoryRaw) else { throw MappingError.missing("category") }
        guard let statusRaw = d["status"] as? String, let status = RideStatus(rawValue: statusRaw) else { throw MappingError.missing("status") }
        guard let pickup = place(d["pickup"]), let destination = place(d["destination"]) else { throw MappingError.missing("places") }
        guard let estimated = fare(d["estimatedFare"]) else { throw MappingError.missing("estimatedFare") }
        var driver: AssignedDriver?
        if let driverId = d["driverId"] as? String, let snapshot = d["driver"] as? [String: Any] {
            let v = snapshot["vehicle"] as? [String: Any] ?? [:]
            let vehicle = Vehicle(id: driverId, make: v["make"] as? String ?? "", model: v["model"] as? String ?? "", color: v["color"] as? String ?? "",
                                  registrationNumber: v["registrationNumber"] as? String ?? "",
                                  category: RideCategory(rawValue: v["category"] as? String ?? "") ?? category, year: v["year"] as? Int ?? 0)
            driver = AssignedDriver(driverId: driverId, name: snapshot["name"] as? String ?? "Driver", rating: number(snapshot["rating"]) ?? 5,
                                    vehicle: vehicle, phoneMasked: snapshot["phoneMasked"] as? String ?? "•••")
        }
        return Ride(
            id: id,
            passengerId: passengerId,
            passengerName: d["passengerName"] as? String ?? "Passenger",
            driver: driver,
            category: category,
            pickup: pickup,
            destination: destination,
            status: status,
            estimatedFare: estimated,
            finalFare: fare(d["finalFare"]),
            cancellationFee: int64(d["cancellationFee"]).map { Money(minorUnits: $0) },
            paymentMethod: PaymentMethod(rawValue: d["paymentMethod"] as? String ?? "") ?? .cash,
            paymentStatus: PaymentStatus(rawValue: d["paymentStatus"] as? String ?? ""),
            idempotencyKey: d["idempotencyKey"] as? String ?? "",
            createdAt: d["createdAt"] as? Date ?? Date(),
            assignedAt: millis(d["assignedAtMs"]),
            startedAt: millis(d["startedAtMs"]),
            completedAt: millis(d["completedAtMs"]),
            events: [],
            passengerRating: d["passengerRating"] as? Int,
            routeIsSimulated: d["routeIsSimulated"] as? Bool ?? false
        )
    }

    static func place(_ value: Any?) -> Place? {
        guard let p = value as? [String: Any], let lat = number(p["lat"]), let lng = number(p["lng"]) else { return nil }
        let name = p["name"] as? String ?? "Location"
        return Place(id: "\(name)-\(lat)-\(lng)", name: name, address: p["address"] as? String ?? "", coordinate: GeoPoint(latitude: lat, longitude: lng))
    }

    static func placeDictionary(_ place: Place) -> [String: Any] {
        ["name": String(place.name.prefix(120)), "address": String(place.address.prefix(300)), "lat": place.coordinate.latitude, "lng": place.coordinate.longitude]
    }

    static func fare(_ value: Any?) -> FareBreakdown? {
        guard let f = value as? [String: Any], let category = RideCategory(rawValue: f["category"] as? String ?? ""), let total = int64(f["total"]) else { return nil }
        func m(_ key: String) -> Money { Money(minorUnits: int64(f[key]) ?? 0) }
        return FareBreakdown(category: category, baseFare: m("baseFare"), distanceCharge: m("distanceCharge"), timeCharge: m("timeCharge"),
                             surgeCharge: m("surgeCharge"), bookingFee: m("bookingFee"), discount: m("discount"),
                             minimumFareAdjustment: m("minimumFareAdjustment"), total: Money(minorUnits: total),
                             surgeBasisPoints: int64(f["surgeBasisPoints"]) ?? 10_000, distanceMeters: Int(int64(f["distanceMeters"]) ?? 0),
                             durationSeconds: Int(int64(f["durationSeconds"]) ?? 0), promoCode: f["promoCode"] as? String)
    }

    static func offer(data d: [String: Any]) -> RideOffer? {
        guard let rideId = d["rideId"] as? String, d["status"] as? String == "PENDING",
              let category = RideCategory(rawValue: d["category"] as? String ?? ""),
              let pickup = d["pickup"] as? [String: Any], let lat = number(pickup["lat"]), let lng = number(pickup["lng"]),
              let expires = millis(d["expiresAtMs"]) else { return nil }
        return RideOffer(rideId: rideId, category: category, pickupName: pickup["name"] as? String ?? "Pickup",
                         pickupCoordinate: GeoPoint(latitude: lat, longitude: lng), destinationName: d["destinationName"] as? String ?? "",
                         distanceToPickupMeters: Int(int64(d["distanceToPickupMeters"]) ?? 0), etaSeconds: Int(int64(d["etaSeconds"]) ?? 60),
                         estimatedFare: Money(minorUnits: int64(d["estimatedFare"]) ?? 0), tripDistanceMeters: Int(int64(d["tripDistanceMeters"]) ?? 0),
                         passengerFirstName: d["passengerFirstName"] as? String ?? "Passenger", expiresAt: expires)
    }

    static func message(id: String, rideId: String, data d: [String: Any], currentUserId: String) -> ChatMessage? {
        guard let sender = d["senderId"] as? String, let text = d["text"] as? String else { return nil }
        let delivery: ChatMessage.DeliveryState = d["readAt"] != nil ? .read : .sent
        return ChatMessage(id: id, rideId: rideId, senderId: sender, text: text, sentAt: d["sentAt"] as? Date ?? Date(), delivery: delivery)
    }

    static func number(_ value: Any?) -> Double? {
        switch value {
        case let v as Double: return v
        case let v as Int: return Double(v)
        case let v as Int64: return Double(v)
        case let v as NSNumber: return v.doubleValue
        default: return nil
        }
    }

    static func int64(_ value: Any?) -> Int64? {
        switch value {
        case let v as Int64: return v
        case let v as Int: return Int64(v)
        case let v as Double: return Int64(v.rounded())
        case let v as NSNumber: return v.int64Value
        default: return nil
        }
    }

    static func millis(_ value: Any?) -> Date? {
        if let date = value as? Date { return date }
        return int64(value).map { Date(timeIntervalSince1970: Double($0) / 1000) }
    }
}
