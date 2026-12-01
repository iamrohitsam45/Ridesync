import SwiftUI
import SwiftData

@main
struct RideSyncApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var container: DependencyContainer
    @State private var session: SessionStore
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let configuration = AppConfiguration.resolve()
        #if canImport(FirebaseCore)
        FirebaseBootstrap.configure(configuration)
        #endif
        let container = DependencyContainer(configuration: configuration)
        _container = State(initialValue: container)
        _session = State(initialValue: SessionStore(auth: container.auth, cache: container.cache, analytics: container.analytics,
                                                    skipOnboarding: configuration.isUITesting && ProcessInfo.processInfo.arguments.contains("-RSSkipOnboarding")))
        Log.app.info("RideSync launched in \(configuration.environment.rawValue, privacy: .public) mode")
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(container)
                .environment(session)
                .modelContainer(container.cache.container)
                .tint(RS.Colors.primary)
                .onOpenURL { url in session.pendingDeepLink = DeepLink(url: url) }
                .task {
                    container.start()
                    session.start()
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: container.appLock.lockIfNeeded()
            case .active: container.location.startForegroundUpdates()
            default: break
            }
        }
    }
}
