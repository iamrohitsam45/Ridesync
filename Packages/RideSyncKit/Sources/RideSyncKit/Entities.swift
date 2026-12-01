import Foundation

public enum UserRole: String, Codable, Sendable, CaseIterable {
    case passenger, driver, admin
}

public struct UserProfile: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public var fullName: String
    public var email: String
    public var phone: String?
    public var role: UserRole
    public var isEmailVerified: Bool
    public var acceptedTermsAt: Date?
    public var rating: Double
    public var trustedContacts: [TrustedContact]
    public var createdAt: Date

    public init(id: String, fullName: String, email: String, phone: String? = nil, role: UserRole, isEmailVerified: Bool = false,
                acceptedTermsAt: Date? = nil, rating: Double = 5.0, trustedContacts: [TrustedContact] = [], createdAt: Date = Date()) {
        self.id = id
        self.fullName = fullName
        self.email = email
        self.phone = phone
        self.role = role
        self.isEmailVerified = isEmailVerified
        self.acceptedTermsAt = acceptedTermsAt
        self.rating = rating
        self.trustedContacts = trustedContacts
        self.createdAt = createdAt
    }

    public var firstName: String { fullName.split(separator: " ").first.map(String.init) ?? fullName }
    public var isProfileComplete: Bool { !fullName.isEmpty && phone != nil && acceptedTermsAt != nil }
}

public struct TrustedContact: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var phone: String
    public init(id: String = UUID().uuidString, name: String, phone: String) {
        self.id = id
        self.name = name
        self.phone = phone
    }
}

public enum DriverVerificationStatus: String, Codable, Sendable {
    case notSubmitted = "NOT_SUBMITTED"
    case pending = "PENDING"
    case verified = "VERIFIED"
    case rejected = "REJECTED"
}

public struct Vehicle: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public var make: String
    public var model: String
    public var color: String
    public var registrationNumber: String
    public var category: RideCategory
    public var year: Int

    public init(id: String, make: String, model: String, color: String, registrationNumber: String, category: RideCategory, year: Int) {
        self.id = id
        self.make = make
        self.model = model
        self.color = color
        self.registrationNumber = registrationNumber
        self.category = category
        self.year = year
    }

    public var displayName: String { "\(color) \(make) \(model)" }
}

public struct DriverProfile: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public var fullName: String
    public var phone: String
    public var licenseNumber: String
    public var verificationStatus: DriverVerificationStatus
    public var vehicle: Vehicle?
    public var rating: Double
    public var completedTrips: Int
    public var uploadedDocuments: [String]

    public init(id: String, fullName: String, phone: String, licenseNumber: String, verificationStatus: DriverVerificationStatus,
                vehicle: Vehicle?, rating: Double = 5.0, completedTrips: Int = 0, uploadedDocuments: [String] = []) {
        self.id = id
        self.fullName = fullName
        self.phone = phone
        self.licenseNumber = licenseNumber
        self.verificationStatus = verificationStatus
        self.vehicle = vehicle
        self.rating = rating
        self.completedTrips = completedTrips
        self.uploadedDocuments = uploadedDocuments
    }
}

public struct Place: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var address: String
    public var coordinate: GeoPoint

    public init(id: String = UUID().uuidString, name: String, address: String, coordinate: GeoPoint) {
        self.id = id
        self.name = name
        self.address = address
        self.coordinate = coordinate
    }
}

public enum SavedPlaceKind: String, Codable, Sendable { case home, work, other }

public struct SavedPlace: Codable, Hashable, Sendable, Identifiable {
    public var id: String { place.id }
    public var kind: SavedPlaceKind
    public var place: Place
    public init(kind: SavedPlaceKind, place: Place) {
        self.kind = kind
        self.place = place
    }
}

public enum PaymentMethod: String, Codable, Sendable, CaseIterable, Identifiable {
    case upi = "UPI"
    case card = "CARD"
    case cash = "CASH"
    case wallet = "WALLET"
    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .upi: return "UPI (demo)"
        case .card: return "Card (sandbox)"
        case .cash: return "Cash"
        case .wallet: return "RideSync Wallet"
        }
    }

    public var symbolName: String {
        switch self {
        case .upi: return "indianrupeesign.circle"
        case .card: return "creditcard"
        case .cash: return "banknote"
        case .wallet: return "wallet.pass"
        }
    }
}

public enum PaymentStatus: String, Codable, Sendable {
    case pending = "PENDING"
    case processing = "PROCESSING"
    case succeeded = "SUCCEEDED"
    case failed = "FAILED"
    case refunded = "REFUNDED"
}

public struct Payment: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let rideId: String
    public let amount: Money
    public let method: PaymentMethod
    public var status: PaymentStatus
    public let idempotencyKey: String
    public var createdAt: Date
    public var failureReason: String?

    public init(id: String, rideId: String, amount: Money, method: PaymentMethod, status: PaymentStatus, idempotencyKey: String,
                createdAt: Date, failureReason: String? = nil) {
        self.id = id
        self.rideId = rideId
        self.amount = amount
        self.method = method
        self.status = status
        self.idempotencyKey = idempotencyKey
        self.createdAt = createdAt
        self.failureReason = failureReason
    }
}

public struct RideLifecycleEvent: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let status: RideStatus
    public let actor: RideActor
    public let at: Date
    public let note: String?
    public init(id: String = UUID().uuidString, status: RideStatus, actor: RideActor, at: Date, note: String? = nil) {
        self.id = id
        self.status = status
        self.actor = actor
        self.at = at
        self.note = note
    }
}

/// Snapshot of the assigned driver shared with the passenger.
public struct AssignedDriver: Codable, Hashable, Sendable {
    public let driverId: String
    public let name: String
    public let rating: Double
    public let vehicle: Vehicle
    public let phoneMasked: String
    public init(driverId: String, name: String, rating: Double, vehicle: Vehicle, phoneMasked: String) {
        self.driverId = driverId
        self.name = name
        self.rating = rating
        self.vehicle = vehicle
        self.phoneMasked = phoneMasked
    }
}

public struct Ride: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let passengerId: String
    public var passengerName: String
    public var driver: AssignedDriver?
    public let category: RideCategory
    public let pickup: Place
    public let destination: Place
    public var status: RideStatus
    public var estimatedFare: FareBreakdown
    public var finalFare: FareBreakdown?
    public var cancellationFee: Money?
    public var paymentMethod: PaymentMethod
    public var paymentStatus: PaymentStatus?
    public let idempotencyKey: String
    public var createdAt: Date
    public var assignedAt: Date?
    public var startedAt: Date?
    public var completedAt: Date?
    public var events: [RideLifecycleEvent]
    public var passengerRating: Int?
    public var routeIsSimulated: Bool

    public init(id: String, passengerId: String, passengerName: String, driver: AssignedDriver? = nil, category: RideCategory, pickup: Place,
                destination: Place, status: RideStatus, estimatedFare: FareBreakdown, finalFare: FareBreakdown? = nil, cancellationFee: Money? = nil,
                paymentMethod: PaymentMethod, paymentStatus: PaymentStatus? = nil, idempotencyKey: String, createdAt: Date,
                assignedAt: Date? = nil, startedAt: Date? = nil, completedAt: Date? = nil, events: [RideLifecycleEvent] = [],
                passengerRating: Int? = nil, routeIsSimulated: Bool = false) {
        self.id = id
        self.passengerId = passengerId
        self.passengerName = passengerName
        self.driver = driver
        self.category = category
        self.pickup = pickup
        self.destination = destination
        self.status = status
        self.estimatedFare = estimatedFare
        self.finalFare = finalFare
        self.cancellationFee = cancellationFee
        self.paymentMethod = paymentMethod
        self.paymentStatus = paymentStatus
        self.idempotencyKey = idempotencyKey
        self.createdAt = createdAt
        self.assignedAt = assignedAt
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.events = events
        self.passengerRating = passengerRating
        self.routeIsSimulated = routeIsSimulated
    }

    /// Amount to charge: final fare, or cancellation fee for cancelled rides.
    public var payableAmount: Money {
        if status == .cancelled { return cancellationFee ?? .zero }
        return (finalFare ?? estimatedFare).total
    }

    /// Applies a validated transition and appends a lifecycle event.
    public mutating func apply(_ newStatus: RideStatus, actor: RideActor, at date: Date, note: String? = nil) throws {
        try RideStateMachine.transition(from: status, to: newStatus, actor: actor)
        status = newStatus
        events.append(RideLifecycleEvent(status: newStatus, actor: actor, at: date, note: note))
        switch newStatus {
        case .driverAssigned: assignedAt = date
        case .inProgress: startedAt = date
        case .completed: completedAt = date
        default: break
        }
    }
}

public struct ChatMessage: Codable, Hashable, Sendable, Identifiable {
    public enum DeliveryState: String, Codable, Sendable { case sending, sent, read, failed }
    public let id: String
    public let rideId: String
    public let senderId: String
    public let text: String
    public let sentAt: Date
    public var delivery: DeliveryState

    public init(id: String = UUID().uuidString, rideId: String, senderId: String, text: String, sentAt: Date, delivery: DeliveryState) {
        self.id = id
        self.rideId = rideId
        self.senderId = senderId
        self.text = text
        self.sentAt = sentAt
        self.delivery = delivery
    }

    public static let maxLength = 500
}

public struct DriverRating: Codable, Hashable, Sendable {
    public let rideId: String
    public let stars: Int
    public let tags: [String]
    public let comment: String?
    public init(rideId: String, stars: Int, tags: [String] = [], comment: String? = nil) {
        self.rideId = rideId
        self.stars = stars
        self.tags = tags
        self.comment = comment
    }
    public var isValid: Bool { (1...5).contains(stars) && (comment?.count ?? 0) <= 500 }
}

public struct AppNotification: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let body: String
    public let createdAt: Date
    public var isRead: Bool
    public init(id: String = UUID().uuidString, title: String, body: String, createdAt: Date, isRead: Bool = false) {
        self.id = id
        self.title = title
        self.body = body
        self.createdAt = createdAt
        self.isRead = isRead
    }
}
