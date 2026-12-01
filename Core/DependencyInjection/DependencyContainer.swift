import Foundation
import Observation
import RideSyncKit

/// Composition root. Chooses Demo or Firebase implementations once, at launch, based on the environment.
/// Views receive it through the SwiftUI environment; view models receive explicit dependencies.
@MainActor
@Observable
final class DependencyContainer {
    let configuration: AppConfiguration
    let auth: AuthRepository
    let rides: RideRepository
    let drivers: DriverRepository
    let payments: PaymentRepository
    let messaging: MessagingRepository
    let accountData: AccountDataRepository
    let assistant: SupportAssistant
    let analytics: AnalyticsTracking

    /// Non-nil only in Demo mode (drives the developer simulation panel).
    let demoBackend: DemoBackend?

    let location: LocationService
    let routes: RouteService
    let network: NetworkMonitor
    let notifications: NotificationService
    let liveActivities: LiveActivityService
    let appLock: AppLock
    let cache: LocalCache

    var isDemo: Bool { configuration.environment == .demo }

    init(configuration: AppConfiguration, inMemoryCache: Bool = false) {
        self.configuration = configuration
        self.location = LocationService(city: configuration.city)
        self.routes = RouteService()
        self.network = NetworkMonitor()
        self.notifications = NotificationService()
        self.liveActivities = LiveActivityService()
        self.appLock = AppLock()
        self.cache = LocalCache(inMemory: inMemoryCache || configuration.isUITesting)
        self.analytics = AnalyticsService(sendToFirebase: configuration.environment == .production)

        switch configuration.environment {
        case .demo:
            let url = configuration.isUITesting ? nil : DependencyContainer.demoWorldURL()
            let backend = DemoBackend(city: configuration.city, persistenceURL: url)
            if configuration.isUITesting {
                Task {
                    var settings = await backend.currentSettings()
                    settings.speedMultiplier = 3
                    settings.offerIntervalSeconds = 3
                    await backend.updateSettings(settings)
                }
            }
            demoBackend = backend
            auth = DemoAuthRepository(backend: backend)
            rides = DemoRideRepository(backend: backend)
            drivers = DemoDriverRepository(backend: backend)
            payments = DemoPaymentRepository(backend: backend)
            messaging = DemoMessagingRepository(backend: backend)
            accountData = DemoAccountDataRepository(backend: backend)
            assistant = OfflineFAQAssistant()
        case .emulator, .production:
            #if canImport(FirebaseAuth) && canImport(FirebaseFirestore) && canImport(FirebaseFunctions) && canImport(FirebaseDatabase) && canImport(FirebaseStorage)
            demoBackend = nil
            auth = FirebaseAuthRepository()
            rides = FirebaseRideRepository()
            drivers = FirebaseDriverRepository()
            payments = FirebasePaymentRepository()
            messaging = FirebaseMessagingRepository()
            accountData = FirebaseAccountDataRepository()
            assistant = CloudSupportAssistant()
            #else
            fatalError("Firebase environment requested without Firebase SDK; AppConfiguration.resolve prevents this.")
            #endif
        }
    }

    static func demoWorldURL() -> URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("ridesync-demo-world.json")
    }

    /// Starts long-running services after launch.
    func start() {
        if let demoBackend {
            Task { await demoBackend.startTicking() }
        }
        liveActivities.endAllStale()
        location.requestWhenInUse()
    }
}
