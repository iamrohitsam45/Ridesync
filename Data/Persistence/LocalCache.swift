import Foundation
import SwiftData
import RideSyncKit

/// SwiftData models for offline-first caching. The server stays the source of truth; cached data
/// is shown immediately and replaced when fresh data arrives.
@Model
final class CachedRide {
    @Attribute(.unique) var id: String
    var ownerId: String
    var payload: Data
    var createdAt: Date

    init(id: String, ownerId: String, payload: Data, createdAt: Date) {
        self.id = id
        self.ownerId = ownerId
        self.payload = payload
        self.createdAt = createdAt
    }
}

@Model
final class CachedRecentDestination {
    @Attribute(.unique) var id: String
    var ownerId: String
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double
    var usedAt: Date

    init(id: String, ownerId: String, name: String, address: String, latitude: Double, longitude: Double, usedAt: Date) {
        self.id = id
        self.ownerId = ownerId
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
        self.usedAt = usedAt
    }
}

@Model
final class CachedProfile {
    @Attribute(.unique) var id: String
    var payload: Data
    var updatedAt: Date

    init(id: String, payload: Data, updatedAt: Date) {
        self.id = id
        self.payload = payload
        self.updatedAt = updatedAt
    }
}

@MainActor
final class LocalCache {
    let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(inMemory: Bool = false) {
        let schema = Schema([CachedRide.self, CachedRecentDestination.self, CachedProfile.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        if let container = try? ModelContainer(for: schema, configurations: [configuration]) {
            self.container = container
        } else {
            // Corrupt store: fall back to memory rather than crash; data re-syncs from the backend.
            // swiftlint:disable:next force_try
            self.container = try! ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        }
    }

    // MARK: Rides

    func cache(rides: [Ride], ownerId: String) {
        for ride in rides {
            guard let data = try? encoder.encode(ride) else { continue }
            let id = ride.id
            let existing = try? context.fetch(FetchDescriptor<CachedRide>(predicate: #Predicate { $0.id == id })).first
            if let existing {
                existing.payload = data
            } else {
                context.insert(CachedRide(id: ride.id, ownerId: ownerId, payload: data, createdAt: ride.createdAt))
            }
        }
        try? context.save()
    }

    func cachedRides(ownerId: String) -> [Ride] {
        var descriptor = FetchDescriptor<CachedRide>(predicate: #Predicate { $0.ownerId == ownerId }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        descriptor.fetchLimit = 100
        let cached = (try? context.fetch(descriptor)) ?? []
        return cached.compactMap { try? decoder.decode(Ride.self, from: $0.payload) }
    }

    // MARK: Recent destinations

    func addRecent(_ place: Place, ownerId: String) {
        let key = "\(ownerId)-\(place.id)"
        if let existing = try? context.fetch(FetchDescriptor<CachedRecentDestination>(predicate: #Predicate { $0.id == key })).first {
            existing.usedAt = Date()
        } else {
            context.insert(CachedRecentDestination(id: key, ownerId: ownerId, name: place.name, address: place.address,
                                                   latitude: place.coordinate.latitude, longitude: place.coordinate.longitude, usedAt: Date()))
        }
        try? context.save()
        SharedStore.saveRecent(.init(id: place.id, name: place.name))
    }

    func recents(ownerId: String, limit: Int = 5) -> [Place] {
        var descriptor = FetchDescriptor<CachedRecentDestination>(predicate: #Predicate { $0.ownerId == ownerId }, sortBy: [SortDescriptor(\.usedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        return ((try? context.fetch(descriptor)) ?? []).map {
            Place(id: String($0.id.dropFirst(ownerId.count + 1)), name: $0.name, address: $0.address, coordinate: GeoPoint(latitude: $0.latitude, longitude: $0.longitude))
        }
    }

    // MARK: Profile

    func cache(profile: UserProfile) {
        guard let data = try? encoder.encode(profile) else { return }
        let id = profile.id
        if let existing = try? context.fetch(FetchDescriptor<CachedProfile>(predicate: #Predicate { $0.id == id })).first {
            existing.payload = data
            existing.updatedAt = Date()
        } else {
            context.insert(CachedProfile(id: id, payload: data, updatedAt: Date()))
        }
        try? context.save()
    }

    /// Data-retention control: wipe all cached personal data (logout / account deletion).
    func clearAll() {
        try? context.delete(model: CachedRide.self)
        try? context.delete(model: CachedRecentDestination.self)
        try? context.delete(model: CachedProfile.self)
        try? context.save()
    }
}
