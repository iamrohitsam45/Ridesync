import Foundation

/// Currency-safe amount stored in integer minor units (paise for INR).
/// Never use Double for money: all arithmetic stays in Int64.
public struct Money: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public let minorUnits: Int64
    public let currency: String

    public init(minorUnits: Int64, currency: String = "INR") {
        self.minorUnits = minorUnits
        self.currency = currency
    }

    public static func rupees(_ value: Int64) -> Money { Money(minorUnits: value * 100) }
    public static func paise(_ value: Int64) -> Money { Money(minorUnits: value) }
    public static let zero = Money(minorUnits: 0)

    public static func + (lhs: Money, rhs: Money) -> Money {
        precondition(lhs.currency == rhs.currency, "Currency mismatch")
        return Money(minorUnits: lhs.minorUnits + rhs.minorUnits, currency: lhs.currency)
    }

    public static func - (lhs: Money, rhs: Money) -> Money {
        precondition(lhs.currency == rhs.currency, "Currency mismatch")
        return Money(minorUnits: lhs.minorUnits - rhs.minorUnits, currency: lhs.currency)
    }

    public static func < (lhs: Money, rhs: Money) -> Bool { lhs.minorUnits < rhs.minorUnits }

    /// Multiplies by a ratio expressed in basis points (10_000 = 1.0) with half-up rounding.
    public func multiplied(byBasisPoints bps: Int64) -> Money {
        Money(minorUnits: Money.roundedDivide(minorUnits * bps, by: 10_000), currency: currency)
    }

    /// Rounds to the nearest whole rupee (half-up), as shown to riders.
    public func roundedToMajorUnit() -> Money {
        Money(minorUnits: Money.roundedDivide(minorUnits, by: 100) * 100, currency: currency)
    }

    /// Integer division with half-up rounding for non-negative values (half away from zero otherwise).
    public static func roundedDivide(_ numerator: Int64, by denominator: Int64) -> Int64 {
        precondition(denominator > 0)
        if numerator >= 0 { return (numerator + denominator / 2) / denominator }
        return -((-numerator + denominator / 2) / denominator)
    }

    /// Formatted like "₹1,234" or "₹1,234.50".
    public var formatted: String {
        let sign = minorUnits < 0 ? "-" : ""
        let absolute = abs(minorUnits)
        let major = absolute / 100
        let minor = absolute % 100
        let grouped = Money.indianGrouping(major)
        let symbol = currency == "INR" ? "₹" : currency + " "
        return minor == 0 ? "\(sign)\(symbol)\(grouped)" : "\(sign)\(symbol)\(grouped).\(String(format: "%02d", minor))"
    }

    public var description: String { formatted }

    /// Indian digit grouping: 12,34,567
    static func indianGrouping(_ value: Int64) -> String {
        let digits = String(value)
        guard digits.count > 3 else { return digits }
        let last3 = digits.suffix(3)
        var rest = String(digits.dropLast(3))
        var groups: [String] = []
        while rest.count > 2 {
            groups.insert(String(rest.suffix(2)), at: 0)
            rest = String(rest.dropLast(2))
        }
        if !rest.isEmpty { groups.insert(rest, at: 0) }
        return groups.joined(separator: ",") + "," + last3
    }
}
