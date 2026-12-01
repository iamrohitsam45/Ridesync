import Foundation

/// Ride lifecycle states. Raw values match the backend and Firestore documents.
public enum RideStatus: String, CaseIterable, Codable, Sendable {
    case requested = "REQUESTED"
    case matching = "MATCHING"
    case driverAssigned = "DRIVER_ASSIGNED"
    case driverEnRoute = "DRIVER_EN_ROUTE"
    case driverArrived = "DRIVER_ARRIVED"
    case inProgress = "IN_PROGRESS"
    case completed = "COMPLETED"
    case paymentPending = "PAYMENT_PENDING"
    case paid = "PAID"
    case cancelled = "CANCELLED"
    case expired = "EXPIRED"
    case matchFailed = "MATCH_FAILED"

    public var isTerminal: Bool {
        switch self {
        case .paid, .cancelled, .expired, .matchFailed: return true
        default: return false
        }
    }

    /// A ride that blocks the passenger/driver from starting another one.
    public var isActive: Bool {
        switch self {
        case .requested, .matching, .driverAssigned, .driverEnRoute, .driverArrived, .inProgress: return true
        default: return false
        }
    }

    /// States in which a driver is committed to the ride.
    public var hasAssignedDriver: Bool {
        switch self {
        case .driverAssigned, .driverEnRoute, .driverArrived, .inProgress, .completed, .paymentPending, .paid: return true
        default: return false
        }
    }

    /// Messaging is allowed only while the ride is operationally live.
    public var allowsMessaging: Bool {
        switch self {
        case .driverAssigned, .driverEnRoute, .driverArrived, .inProgress: return true
        default: return false
        }
    }

    public var displayTitle: String {
        switch self {
        case .requested: return "Ride requested"
        case .matching: return "Finding your driver"
        case .driverAssigned: return "Driver assigned"
        case .driverEnRoute: return "Driver on the way"
        case .driverArrived: return "Driver has arrived"
        case .inProgress: return "On trip"
        case .completed: return "Trip completed"
        case .paymentPending: return "Payment pending"
        case .paid: return "Paid"
        case .cancelled: return "Cancelled"
        case .expired: return "Request expired"
        case .matchFailed: return "No drivers available"
        }
    }

    /// 0…1 progress for UI / Live Activity.
    public var progress: Double {
        switch self {
        case .requested: return 0.05
        case .matching: return 0.1
        case .driverAssigned: return 0.2
        case .driverEnRoute: return 0.3
        case .driverArrived: return 0.45
        case .inProgress: return 0.7
        case .completed, .paymentPending: return 0.95
        case .paid: return 1
        case .cancelled, .expired, .matchFailed: return 0
        }
    }
}

/// Who is attempting a transition.
public enum RideActor: String, Codable, Sendable, CaseIterable {
    case passenger, driver, system, admin
}

public enum RideTransitionError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidTransition(from: RideStatus, to: RideStatus)
    case actorNotAllowed(actor: RideActor, from: RideStatus, to: RideStatus)
    case alreadyTerminal(RideStatus)

    public var description: String {
        switch self {
        case let .invalidTransition(from, to): return "Cannot move ride from \(from.rawValue) to \(to.rawValue)"
        case let .actorNotAllowed(actor, from, to): return "\(actor.rawValue) may not move ride from \(from.rawValue) to \(to.rawValue)"
        case let .alreadyTerminal(status): return "Ride is already \(status.rawValue)"
        }
    }
}

/// Single source of truth for allowed ride transitions (mirrored in backend/functions/src/rides/stateMachine.ts).
public enum RideStateMachine {
    /// from -> (to -> allowed actors)
    public static let transitions: [RideStatus: [RideStatus: Set<RideActor>]] = [
        .requested: [
            .matching: [.system],
            .cancelled: [.passenger, .system, .admin]
        ],
        .matching: [
            .driverAssigned: [.system, .driver],
            .matchFailed: [.system],
            .expired: [.system],
            .cancelled: [.passenger, .system, .admin]
        ],
        .driverAssigned: [
            .driverEnRoute: [.driver, .system],
            .cancelled: [.passenger, .driver, .system, .admin]
        ],
        .driverEnRoute: [
            .driverArrived: [.driver],
            .cancelled: [.passenger, .driver, .system, .admin]
        ],
        .driverArrived: [
            .inProgress: [.driver],
            .cancelled: [.passenger, .driver, .system, .admin]
        ],
        .inProgress: [
            .completed: [.driver],
            .cancelled: [.admin] // safety escalation only
        ],
        .completed: [
            .paymentPending: [.system]
        ],
        .paymentPending: [
            .paid: [.system, .admin]
        ]
    ]

    public static func canTransition(from: RideStatus, to: RideStatus, actor: RideActor) -> Bool {
        transitions[from]?[to]?.contains(actor) ?? false
    }

    /// Validates and returns the new state, or throws a descriptive error.
    @discardableResult
    public static func transition(from: RideStatus, to: RideStatus, actor: RideActor) throws -> RideStatus {
        if from.isTerminal { throw RideTransitionError.alreadyTerminal(from) }
        guard let allowedActors = transitions[from]?[to] else {
            throw RideTransitionError.invalidTransition(from: from, to: to)
        }
        guard allowedActors.contains(actor) else {
            throw RideTransitionError.actorNotAllowed(actor: actor, from: from, to: to)
        }
        return to
    }

    public static func nextStates(from: RideStatus, actor: RideActor) -> [RideStatus] {
        (transitions[from] ?? [:])
            .filter { $0.value.contains(actor) }
            .map(\.key)
            .sorted { $0.rawValue < $1.rawValue }
    }

    /// The forward ("happy path") successor, used by simulations.
    public static func happyPathSuccessor(of status: RideStatus) -> RideStatus? {
        switch status {
        case .requested: return .matching
        case .matching: return .driverAssigned
        case .driverAssigned: return .driverEnRoute
        case .driverEnRoute: return .driverArrived
        case .driverArrived: return .inProgress
        case .inProgress: return .completed
        case .completed: return .paymentPending
        case .paymentPending: return .paid
        default: return nil
        }
    }
}
