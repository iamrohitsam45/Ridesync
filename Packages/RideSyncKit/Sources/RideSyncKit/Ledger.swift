@preconcurrency import Foundation

public struct WalletTransaction: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case topUp = "TOP_UP", ridePayment = "RIDE_PAYMENT", refund = "REFUND", cashback = "CASHBACK" }
    public let id: String
    public let kind: Kind
    /// Positive = credit, negative = debit.
    public let amount: Money
    public let createdAt: Date
    public let reference: String?

    public init(id: String, kind: Kind, amount: Money, createdAt: Date, reference: String? = nil) {
        self.id = id
        self.kind = kind
        self.amount = amount
        self.createdAt = createdAt
        self.reference = reference
    }
}

public enum WalletError: Error, Equatable, Sendable {
    case insufficientFunds(balance: Money, required: Money)
    case invalidAmount
    case topUpLimitExceeded
}

/// Append-only wallet ledger. Applying the same transaction id twice is a no-op (idempotent),
/// and debits can never take the balance below zero. The backend enforces the same invariants
/// inside a Firestore transaction.
public struct WalletLedger: Codable, Hashable, Sendable {
    public static let maxTopUp = Money.rupees(10_000)
    public static let maxBalance = Money.rupees(50_000)

    public private(set) var balance: Money = .zero
    public private(set) var transactions: [WalletTransaction] = []

    public init() {}

    /// Returns `true` if applied, `false` if it was a duplicate.
    @discardableResult
    public mutating func apply(_ transaction: WalletTransaction) throws -> Bool {
        if transactions.contains(where: { $0.id == transaction.id }) { return false }
        guard transaction.amount.minorUnits != 0 else { throw WalletError.invalidAmount }
        switch transaction.kind {
        case .topUp:
            guard transaction.amount.minorUnits > 0 else { throw WalletError.invalidAmount }
            guard transaction.amount <= Self.maxTopUp, balance + transaction.amount <= Self.maxBalance else { throw WalletError.topUpLimitExceeded }
        case .ridePayment:
            guard transaction.amount.minorUnits < 0 else { throw WalletError.invalidAmount }
            let required = Money(minorUnits: -transaction.amount.minorUnits)
            guard balance >= required else { throw WalletError.insufficientFunds(balance: balance, required: required) }
        case .refund, .cashback:
            guard transaction.amount.minorUnits > 0 else { throw WalletError.invalidAmount }
        }
        balance = balance + transaction.amount
        transactions.append(transaction)
        return true
    }
}

/// Earnings aggregation for drivers. Commission in basis points (2000 = 20%).
public struct EarningsCalculator: Sendable {
    public struct Trip: Codable, Hashable, Sendable {
        public let rideId: String
        public let fare: Money
        public let distanceMeters: Int
        public let completedAt: Date
        public init(rideId: String, fare: Money, distanceMeters: Int, completedAt: Date) {
            self.rideId = rideId
            self.fare = fare
            self.distanceMeters = distanceMeters
            self.completedAt = completedAt
        }
    }

    public struct Summary: Hashable, Sendable {
        public let gross: Money
        public let commission: Money
        public let net: Money
        public let trips: Int
        public let distanceMeters: Int
    }

    public struct DailyPoint: Hashable, Sendable, Identifiable {
        public var id: Date { day }
        public let day: Date
        public let net: Money
        public let trips: Int
    }

    public let commissionBasisPoints: Int64
    public let calendar: Calendar

    public init(commissionBasisPoints: Int64 = 2_000, calendar: Calendar = Calendar(identifier: .gregorian)) {
        self.commissionBasisPoints = commissionBasisPoints
        self.calendar = calendar
    }

    public func summary(_ trips: [Trip], from start: Date, to end: Date) -> Summary {
        let inRange = trips.filter { $0.completedAt >= start && $0.completedAt < end }
        let gross = inRange.reduce(Money.zero) { $0 + $1.fare }
        // Commission is computed per trip so totals match per-trip payout statements.
        let commission = inRange.reduce(Money.zero) { $0 + $1.fare.multiplied(byBasisPoints: commissionBasisPoints) }
        return Summary(gross: gross, commission: commission, net: gross - commission, trips: inRange.count,
                       distanceMeters: inRange.reduce(0) { $0 + $1.distanceMeters })
    }

    /// One point per calendar day in [start, end), including empty days.
    public func daily(_ trips: [Trip], from start: Date, to end: Date) -> [DailyPoint] {
        var points: [DailyPoint] = []
        var day = calendar.startOfDay(for: start)
        while day < end {
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            let s = summary(trips, from: day, to: next)
            points.append(DailyPoint(day: day, net: s.net, trips: s.trips))
            day = next
        }
        return points
    }
}

/// Caches the result of an operation by idempotency key so that retries (network drops, double taps)
/// return the original result instead of creating duplicates.
public actor IdempotencyStore<Value: Sendable> {
    private var completed: [String: Value] = [:]
    private var inFlight: [String: Task<Value, Error>] = [:]

    public init() {}

    public func run(key: String, operation: @escaping @Sendable () async throws -> Value) async throws -> Value {
        if let value = completed[key] { return value }
        if let task = inFlight[key] { return try await task.value }
        let task = Task { try await operation() }
        inFlight[key] = task
        do {
            let value = try await task.value
            completed[key] = value
            inFlight[key] = nil
            return value
        } catch {
            inFlight[key] = nil // failures may be retried with the same key
            throw error
        }
    }

    public func cachedValue(for key: String) -> Value? { completed[key] }
}
