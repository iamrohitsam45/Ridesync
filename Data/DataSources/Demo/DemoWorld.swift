import Foundation
import RideSyncKit

/// Developer-panel controls for the simulation. Everything here is demo-only.
struct SimulationSettings: Codable, Equatable, Sendable {
    /// Simulated fleet drivers accept passenger requests automatically.
    var autoAcceptRides = true
    /// Next passenger request ends in MATCH_FAILED.
    var forceMatchFailure = false
    /// Every repository call throws `.network` (exercise offline/error UI).
    var simulateNetworkFailure = false
    /// UPI/Card sandbox payments are declined.
    var simulatePaymentFailure = false
    /// Driver mode: move the driver along the route automatically (otherwise real GPS is used).
    var autoDrive = true
    /// Multiplies all simulated time (1 = default compressed demo pace).
    var speedMultiplier: Double = 1
    /// Driver mode: seconds between simulated incoming requests while online.
    var offerIntervalSeconds: Double = 6
}

/// Demo-only credentials (never used outside Demo mode).
struct DemoAccount: Codable, Sendable {
    var profile: UserProfile
    var password: String
    var profileCompleted: Bool
}

/// Per-ride simulation bookkeeping.
struct SimRideState: Codable, Sendable {
    var vehicleId: String?
    var secondsInStatus: Double = 0
    var approachRoute: RoutePath?
    var tripRoute: RoutePath
    var progress: Double = 0
    var otp: RideOTP
    var driverLocation: GeoPoint?
    var driverHeading: Double = 0
    var isDriverModeRide: Bool
    var offerExpiresAt: Date?
}

/// Simulated fleet vehicle roaming Bengaluru.
struct SimVehicle: Sendable {
    let id: String
    let driverName: String
    let rating: Double
    let phone: String
    let vehicle: Vehicle
    var route: RoutePath
    var progress: Double
    var position: GeoPoint
    var heading: Double
    var busyRideId: String?
    var category: RideCategory { vehicle.category }
}

/// The persisted simulated world (Codable snapshot enables relaunch recovery in Demo mode).
struct DemoWorld: Codable, Sendable {
    var accounts: [String: DemoAccount] = [:]
    var currentUserId: String?
    var rides: [String: Ride] = [:]
    var sim: [String: SimRideState] = [:]
    var wallets: [String: WalletLedger] = [:]
    var messages: [String: [ChatMessage]] = [:]
    var driverProfiles: [String: DriverProfile] = [:]
    var savedPlaces: [String: [SavedPlace]] = [:]
    var notifications: [String: [AppNotification]] = [:]
    /// idempotencyKey → "SUCCEEDED" or failure reason.
    var paymentResults: [String: String] = [:]
    var driverOnlineSeconds: [String: Double] = [:]
    var supportTickets: [String] = []
    var clock: Date
    var counter: Int = 0
    var schemaVersion = 1
}

enum DemoFixtures {
    static let passengerId = "demo-passenger"
    static let driverId = "demo-driver"
    static let password = "Demo@1234"
    static let passengerEmail = "aarav@ridesync.demo"
    static let driverEmail = "priya@ridesync.demo"

    static let driverVehicle = Vehicle(id: "veh-demo-driver", make: "Maruti Suzuki", model: "Dzire", color: "White",
                                       registrationNumber: "KA01AB4321", category: .mini, year: 2022)

    static let fleetNames = ["Ravi Kumar", "Suresh Gowda", "Anita Rao", "Mohammed Irfan", "Deepak Shetty", "Kavya Reddy",
                             "Manjunath B", "Farah Khan", "Vikram Singh", "Lakshmi Iyer", "Arjun Menon", "Sneha Patil"]
    static let passengerNames = ["Ananya", "Rahul", "Meera", "Karthik", "Zoya", "Nikhil", "Divya", "Imran"]
    static let makes: [RideCategory: [(String, String)]] = [
        .bike: [("Honda", "Activa 6G"), ("TVS", "Jupiter"), ("Bajaj", "Pulsar 150")],
        .auto: [("Bajaj", "RE Compact"), ("Piaggio", "Ape City"), ("TVS", "King")],
        .mini: [("Maruti Suzuki", "Swift"), ("Hyundai", "i20"), ("Tata", "Tiago")],
        .premium: [("Honda", "City"), ("Toyota", "Corolla Altis")],
        .xl: [("Toyota", "Innova Crysta")]
    ]
    static let colors = ["White", "Silver", "Grey", "Blue", "Red", "Black"]
    static let quickReplies = ["I'm on my way", "I've reached the pickup point", "Please wait 2 minutes", "Where exactly are you?", "Okay, thanks!"]
}
