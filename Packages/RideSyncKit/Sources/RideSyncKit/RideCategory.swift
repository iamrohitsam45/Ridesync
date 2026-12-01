import Foundation

/// Ride categories. Rates are fictional, configurable demo values — not market prices.
public enum RideCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case bike = "BIKE"
    case auto = "AUTO"
    case mini = "MINI"
    case premium = "PREMIUM"
    case xl = "XL"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bike: return "RideSync Bike"
        case .auto: return "RideSync Auto"
        case .mini: return "RideSync Mini"
        case .premium: return "RideSync Premium"
        case .xl: return "RideSync XL"
        }
    }

    public var shortName: String {
        switch self {
        case .bike: return "Bike"
        case .auto: return "Auto"
        case .mini: return "Mini"
        case .premium: return "Premium"
        case .xl: return "XL"
        }
    }

    public var seats: Int {
        switch self {
        case .bike: return 1
        case .auto: return 3
        case .mini, .premium: return 4
        case .xl: return 6
        }
    }

    /// SF Symbol name used by the app.
    public var symbolName: String {
        switch self {
        case .bike: return "scooter"
        case .auto: return "car.side"
        case .mini: return "car.fill"
        case .premium: return "car.rear.fill"
        case .xl: return "bus.fill"
        }
    }

    /// Average city speed used by the simulator and for ETA fallbacks (km/h).
    public var averageSpeedKmh: Double {
        switch self {
        case .bike: return 26
        case .auto: return 20
        case .mini, .premium: return 22
        case .xl: return 20
        }
    }
}

/// Pricing configuration for a category, in paise.
public struct FarePolicy: Codable, Hashable, Sendable {
    public var baseFare: Money
    public var perKilometer: Money
    public var perMinute: Money
    public var minimumFare: Money
    public var bookingFee: Money
    public var cancellationFee: Money

    public init(baseFare: Money, perKilometer: Money, perMinute: Money, minimumFare: Money, bookingFee: Money, cancellationFee: Money) {
        self.baseFare = baseFare
        self.perKilometer = perKilometer
        self.perMinute = perMinute
        self.minimumFare = minimumFare
        self.bookingFee = bookingFee
        self.cancellationFee = cancellationFee
    }

    /// Default demo policies — mirrored in backend/functions/src/pricing/policies.ts and shared/fare-test-vectors.json.
    public static func `default`(for category: RideCategory) -> FarePolicy {
        switch category {
        case .bike:
            return FarePolicy(baseFare: .rupees(25), perKilometer: .rupees(8), perMinute: .rupees(1),
                              minimumFare: .rupees(30), bookingFee: .rupees(2), cancellationFee: .rupees(15))
        case .auto:
            return FarePolicy(baseFare: .rupees(40), perKilometer: .rupees(12), perMinute: .paise(150),
                              minimumFare: .rupees(50), bookingFee: .rupees(3), cancellationFee: .rupees(25))
        case .mini:
            return FarePolicy(baseFare: .rupees(60), perKilometer: .rupees(15), perMinute: .rupees(2),
                              minimumFare: .rupees(80), bookingFee: .rupees(5), cancellationFee: .rupees(40))
        case .premium:
            return FarePolicy(baseFare: .rupees(100), perKilometer: .rupees(22), perMinute: .rupees(3),
                              minimumFare: .rupees(130), bookingFee: .rupees(8), cancellationFee: .rupees(60))
        case .xl:
            return FarePolicy(baseFare: .rupees(150), perKilometer: .rupees(28), perMinute: .rupees(4),
                              minimumFare: .rupees(190), bookingFee: .rupees(10), cancellationFee: .rupees(75))
        }
    }
}
