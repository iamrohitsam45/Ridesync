import Foundation

/// A promotional discount.
public enum Promotion: Codable, Hashable, Sendable {
    /// Percentage off (basis points, 1000 = 10%) capped at `maxDiscount`.
    case percentage(code: String, basisPoints: Int64, maxDiscount: Money)
    /// Flat amount off.
    case flat(code: String, amount: Money)

    public var code: String {
        switch self {
        case .percentage(let code, _, _), .flat(let code, _): return code
        }
    }
}

/// Itemised fare. All amounts in paise.
public struct FareBreakdown: Codable, Hashable, Sendable {
    public let category: RideCategory
    public let baseFare: Money
    public let distanceCharge: Money
    public let timeCharge: Money
    public let surgeCharge: Money
    public let bookingFee: Money
    public let discount: Money
    public let minimumFareAdjustment: Money
    public let total: Money
    public let surgeBasisPoints: Int64
    public let distanceMeters: Int
    public let durationSeconds: Int
    public let promoCode: String?

    public init(category: RideCategory, baseFare: Money, distanceCharge: Money, timeCharge: Money, surgeCharge: Money,
                bookingFee: Money, discount: Money, minimumFareAdjustment: Money, total: Money, surgeBasisPoints: Int64,
                distanceMeters: Int, durationSeconds: Int, promoCode: String?) {
        self.category = category
        self.baseFare = baseFare
        self.distanceCharge = distanceCharge
        self.timeCharge = timeCharge
        self.surgeCharge = surgeCharge
        self.bookingFee = bookingFee
        self.discount = discount
        self.minimumFareAdjustment = minimumFareAdjustment
        self.total = total
        self.surgeBasisPoints = surgeBasisPoints
        self.distanceMeters = distanceMeters
        self.durationSeconds = durationSeconds
        self.promoCode = promoCode
    }

    public var subtotal: Money { baseFare + distanceCharge + timeCharge }
}

public enum FareError: Error, Equatable, Sendable {
    case invalidDistance
    case invalidDuration
    case invalidSurge
    case invalidPromotion
}

/// Deterministic fare engine.
///
/// Fare = base + distance + time + surge + booking fee − discount, floored at the category minimum
/// and rounded half-up to the nearest rupee. The backend (`backend/functions/src/pricing/fareEngine.ts`)
/// implements the identical algorithm and is authoritative; the client uses this only for estimates.
public struct FareEngine: Sendable {
    public static let minSurgeBasisPoints: Int64 = 10_000
    public static let maxSurgeBasisPoints: Int64 = 30_000
    /// Hard sanity cap on a single trip (300 km / 10 h) to reject corrupted input.
    public static let maxDistanceMeters = 300_000
    public static let maxDurationSeconds = 36_000

    public var policies: [RideCategory: FarePolicy]

    public init(policies: [RideCategory: FarePolicy] = Dictionary(uniqueKeysWithValues: RideCategory.allCases.map { ($0, FarePolicy.default(for: $0)) })) {
        self.policies = policies
    }

    public func policy(for category: RideCategory) -> FarePolicy {
        policies[category] ?? FarePolicy.default(for: category)
    }

    public func estimate(category: RideCategory,
                         distanceMeters: Int,
                         durationSeconds: Int,
                         surgeBasisPoints: Int64 = 10_000,
                         promotion: Promotion? = nil) throws -> FareBreakdown {
        guard distanceMeters >= 0, distanceMeters <= Self.maxDistanceMeters else { throw FareError.invalidDistance }
        guard durationSeconds >= 0, durationSeconds <= Self.maxDurationSeconds else { throw FareError.invalidDuration }
        guard surgeBasisPoints >= Self.minSurgeBasisPoints, surgeBasisPoints <= Self.maxSurgeBasisPoints else { throw FareError.invalidSurge }

        let policy = policy(for: category)
        // distance: perKm * meters / 1000 ; time: perMinute * seconds / 60 (half-up rounding in paise)
        let distanceCharge = Money(minorUnits: Money.roundedDivide(policy.perKilometer.minorUnits * Int64(distanceMeters), by: 1000))
        let timeCharge = Money(minorUnits: Money.roundedDivide(policy.perMinute.minorUnits * Int64(durationSeconds), by: 60))
        let subtotal = policy.baseFare + distanceCharge + timeCharge
        let surgeCharge = subtotal.multiplied(byBasisPoints: surgeBasisPoints - 10_000)
        let gross = subtotal + surgeCharge + policy.bookingFee

        let discount = try Self.discount(for: promotion, gross: gross)
        let afterDiscount = gross - discount
        let floored = max(afterDiscount, policy.minimumFare)
        let minimumAdjustment = floored - afterDiscount
        let total = floored.roundedToMajorUnit()

        return FareBreakdown(category: category, baseFare: policy.baseFare, distanceCharge: distanceCharge, timeCharge: timeCharge,
                             surgeCharge: surgeCharge, bookingFee: policy.bookingFee, discount: discount,
                             minimumFareAdjustment: minimumAdjustment, total: total, surgeBasisPoints: surgeBasisPoints,
                             distanceMeters: distanceMeters, durationSeconds: durationSeconds, promoCode: promotion?.code)
    }

    /// Estimates for every category, sorted by price.
    public func estimates(distanceMeters: Int, durationSeconds: Int, surgeBasisPoints: Int64 = 10_000, promotion: Promotion? = nil) throws -> [FareBreakdown] {
        try RideCategory.allCases
            .map { try estimate(category: $0, distanceMeters: distanceMeters, durationSeconds: durationSeconds, surgeBasisPoints: surgeBasisPoints, promotion: promotion) }
            .sorted { $0.total < $1.total }
    }

    /// Cancellation fee applies only once a driver has been assigned for longer than the grace period,
    /// or once the driver has arrived. Passengers cancelling while matching pay nothing.
    public func cancellationFee(category: RideCategory, status: RideStatus, secondsSinceAssignment: Int, cancelledBy: RideActor, graceSeconds: Int = 120) -> Money {
        guard cancelledBy == .passenger else { return .zero }
        switch status {
        case .driverArrived:
            return policy(for: category).cancellationFee
        case .driverAssigned, .driverEnRoute:
            return secondsSinceAssignment > graceSeconds ? policy(for: category).cancellationFee : .zero
        default:
            return .zero
        }
    }

    static func discount(for promotion: Promotion?, gross: Money) throws -> Money {
        guard let promotion else { return .zero }
        switch promotion {
        case .percentage(_, let bps, let cap):
            guard bps > 0, bps <= 10_000, cap.minorUnits >= 0 else { throw FareError.invalidPromotion }
            return min(gross.multiplied(byBasisPoints: bps), cap, gross)
        case .flat(_, let amount):
            guard amount.minorUnits >= 0 else { throw FareError.invalidPromotion }
            return min(amount, gross)
        }
    }
}
