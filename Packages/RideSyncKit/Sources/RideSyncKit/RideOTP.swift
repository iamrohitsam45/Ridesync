import Foundation

public enum OTPVerificationResult: Equatable, Sendable {
    case verified
    case incorrect(remainingAttempts: Int)
    case locked
    case expired
    case alreadyUsed
}

/// Ride-start verification PIN with expiry and attempt limits.
/// In Firebase mode the code lives only on the server (`rides/{id}/private/otp`) and the passenger
/// reads it through a callable; this type implements the same rules for Demo mode and tests.
public struct RideOTP: Codable, Hashable, Sendable {
    public static let digits = 4
    public static let maxAttempts = 3
    public static let validity: TimeInterval = 30 * 60

    public let code: String
    public let issuedAt: Date
    public private(set) var failedAttempts: Int = 0
    public private(set) var isUsed = false

    public init(code: String, issuedAt: Date) {
        self.code = code
        self.issuedAt = issuedAt
    }

    public static func generate<G: RandomNumberGenerator>(issuedAt: Date, using generator: inout G) -> RideOTP {
        let value = Int.random(in: 0..<10_000, using: &generator)
        return RideOTP(code: String(format: "%04d", value), issuedAt: issuedAt)
    }

    public static func generate(issuedAt: Date = Date()) -> RideOTP {
        var rng = SystemRandomNumberGenerator()
        return generate(issuedAt: issuedAt, using: &rng)
    }

    public func isExpired(at now: Date) -> Bool { now.timeIntervalSince(issuedAt) > Self.validity }

    public mutating func verify(_ candidate: String, at now: Date) -> OTPVerificationResult {
        if isUsed { return .alreadyUsed }
        if failedAttempts >= Self.maxAttempts { return .locked }
        if isExpired(at: now) { return .expired }
        let normalized = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.constantTimeEquals(normalized, code) {
            isUsed = true
            return .verified
        }
        failedAttempts += 1
        return failedAttempts >= Self.maxAttempts ? .locked : .incorrect(remainingAttempts: Self.maxAttempts - failedAttempts)
    }

    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }
}
