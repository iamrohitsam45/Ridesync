import Foundation
import Observation
import RideSyncKit

/// Observes authentication state and exposes it to the root view.
@MainActor
@Observable
final class SessionStore {
    private(set) var state: AuthState = .unknown
    private(set) var hasSeenOnboarding: Bool
    var preferredRole: UserRole = .passenger
    var pendingDeepLink: DeepLink?

    private let auth: AuthRepository
    private let cache: LocalCache
    private let analytics: AnalyticsTracking
    private var observation: Task<Void, Never>?
    private static let onboardingKey = "hasSeenOnboarding"

    init(auth: AuthRepository, cache: LocalCache, analytics: AnalyticsTracking, skipOnboarding: Bool = false) {
        self.auth = auth
        self.cache = cache
        self.analytics = analytics
        self.hasSeenOnboarding = skipOnboarding || UserDefaults.standard.bool(forKey: Self.onboardingKey)
    }

    func start() {
        guard observation == nil else { return }
        observation = Task { [weak self, auth] in
            for await state in auth.authStates() {
                guard let self else { return }
                let wasSignedIn = self.state.user != nil
                self.state = state
                if let user = state.user {
                    self.cache.cache(profile: user)
                    if !wasSignedIn { self.analytics.track(.loginCompleted, [.role: user.role.rawValue]) }
                }
            }
        }
    }

    func completeOnboarding(role: UserRole) {
        preferredRole = role
        hasSeenOnboarding = true
        UserDefaults.standard.set(true, forKey: Self.onboardingKey)
    }

    func signOut() async {
        try? await auth.signOut()
        cache.clearAll()
    }
}

/// Deep links: ridesync://book, ridesync://book?place=<id>, ridesync://ride/<id>
enum DeepLink: Equatable {
    case book(placeId: String?)
    case ride(id: String)

    init?(url: URL) {
        guard url.scheme == "ridesync" else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        switch url.host {
        case "book": self = .book(placeId: components?.queryItems?.first { $0.name == "place" }?.value)
        case "ride":
            guard let id = url.pathComponents.dropFirst().first else { return nil }
            self = .ride(id: id)
        default: return nil
        }
    }
}
