import Foundation
import RideSyncKit

/// User-facing error taxonomy. Repositories map transport/SDK errors into these.
enum AppError: LocalizedError, Equatable, Sendable {
    case network
    case unauthenticated
    case permissionDenied
    case validation(String)
    case conflict(String)
    case notFound(String)
    case expired(String)
    case rateLimited
    case paymentFailed(String)
    case server(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .network: return "You appear to be offline. Check your connection and try again."
        case .unauthenticated: return "Your session has expired. Please sign in again."
        case .permissionDenied: return "You don't have permission to do that."
        case .validation(let message), .conflict(let message), .notFound(let message), .expired(let message),
             .paymentFailed(let message), .server(let message), .unsupported(let message):
            return message
        case .rateLimited: return "Too many attempts. Please wait a moment and try again."
        }
    }

    /// Whether automatic retry with backoff is appropriate.
    var isRetryable: Bool {
        switch self {
        case .network, .server: return true
        default: return false
        }
    }

    static func from(_ error: Error) -> AppError {
        if let appError = error as? AppError { return appError }
        if let validation = error as? ValidationError { return .validation(validation.description) }
        if let transition = error as? RideTransitionError { return .conflict(transition.description) }
        if let wallet = error as? WalletError {
            switch wallet {
            case .insufficientFunds: return .paymentFailed("Insufficient wallet balance. Top up or choose another method.")
            case .invalidAmount: return .validation("Invalid amount.")
            case .topUpLimitExceeded: return .validation("Top-up exceeds the wallet limit.")
            }
        }
        if let urlError = error as? URLError, [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost].contains(urlError.code) {
            return .network
        }
        return .server(error.localizedDescription)
    }
}
