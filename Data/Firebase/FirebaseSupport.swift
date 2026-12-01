#if canImport(FirebaseAuth) && canImport(FirebaseFirestore) && canImport(FirebaseFunctions) && canImport(FirebaseDatabase)
import FirebaseAuth
import FirebaseDatabase
import FirebaseFirestore
import FirebaseFunctions
import Foundation
import RideSyncKit

/// Typed wrapper around callable Cloud Functions with error mapping to AppError.
struct FunctionsClient: Sendable {
    static let region = "asia-south1"

    func call(_ name: String, _ data: [String: Any] = [:]) async throws -> [String: Any] {
        do {
            let result = try await Functions.functions(region: Self.region).httpsCallable(name).call(data)
            return result.data as? [String: Any] ?? [:]
        } catch {
            throw Self.map(error)
        }
    }

    static func map(_ error: Error) -> AppError {
        let ns = error as NSError
        if ns.domain == FunctionsErrorDomain, let code = FunctionsErrorCode(rawValue: ns.code) {
            let message = ns.localizedDescription
            switch code {
            case .unauthenticated: return .unauthenticated
            case .permissionDenied: return .permissionDenied
            case .invalidArgument: return .validation(message)
            case .alreadyExists, .failedPrecondition, .aborted: return .conflict(message)
            case .notFound: return .notFound(message)
            case .deadlineExceeded: return .expired(message)
            case .resourceExhausted: return .rateLimited
            case .unavailable: return .network
            default: return .server(message)
            }
        }
        if ns.domain == FirestoreErrorDomain {
            switch FirestoreErrorCode.Code(rawValue: ns.code) {
            case .permissionDenied: return .permissionDenied
            case .unavailable: return .network
            case .notFound: return .notFound("Not found.")
            default: break
            }
        }
        return AppError.from(error)
    }
}

enum FirebaseHelpers {
    static func uid() throws -> String {
        guard let uid = Auth.auth().currentUser?.uid else { throw AppError.unauthenticated }
        return uid
    }

    /// Converts Firestore Timestamps to Date recursively so mappers stay Firebase-agnostic.
    static func normalize(_ value: Any) -> Any {
        if let ts = value as? Timestamp { return ts.dateValue() }
        if let dict = value as? [String: Any] { return dict.mapValues(normalize) }
        if let array = value as? [Any] { return array.map(normalize) }
        return value
    }

    static func data(_ snapshot: DocumentSnapshot) -> [String: Any] {
        (normalize(snapshot.data() ?? [:]) as? [String: Any]) ?? [:]
    }

    static func ride(_ snapshot: DocumentSnapshot) throws -> Ride {
        try FirestoreMapper.ride(id: snapshot.documentID, data: data(snapshot))
    }

    static func fetchRide(_ id: String) async throws -> Ride {
        do {
            let snapshot = try await Firestore.firestore().collection("rides").document(id).getDocument()
            guard snapshot.exists else { throw AppError.notFound("Ride not found.") }
            return try ride(snapshot)
        } catch let error as AppError {
            throw error
        } catch {
            throw FunctionsClient.map(error)
        }
    }

    static func geohash(_ point: RideSyncKit.GeoPoint) -> String { Geohash.encode(point, precision: 9) }
}
#endif
