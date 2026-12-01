#if canImport(FirebaseCore)
import FirebaseCore
import Foundation
#if canImport(FirebaseAppCheck)
import FirebaseAppCheck
#endif
#if canImport(FirebaseAuth)
import FirebaseAuth
#endif
#if canImport(FirebaseFirestore)
import FirebaseFirestore
#endif
#if canImport(FirebaseFunctions)
import FirebaseFunctions
#endif
#if canImport(FirebaseDatabase)
import FirebaseDatabase
#endif
#if canImport(FirebaseStorage)
import FirebaseStorage
#endif

#if canImport(FirebaseAppCheck)
/// App Attest in production; the debug provider for the emulator and debug builds.
final class RideSyncAppCheckFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        #if DEBUG
        return AppCheckDebugProvider(app: app)
        #else
        return AppAttestProvider(app: app)
        #endif
    }
}
#endif

enum FirebaseBootstrap {
    /// Configures Firebase for the emulator or production. Never called in Demo mode.
    static func configure(_ configuration: AppConfiguration) {
        guard configuration.environment != .demo, FirebaseApp.app() == nil else { return }
        #if canImport(FirebaseAppCheck)
        AppCheck.setAppCheckProviderFactory(RideSyncAppCheckFactory())
        #endif
        FirebaseApp.configure()

        guard configuration.environment == .emulator else { return }
        let host = configuration.emulatorHost
        #if canImport(FirebaseAuth)
        Auth.auth().useEmulator(withHost: host, port: 9099)
        #endif
        #if canImport(FirebaseFirestore)
        let settings = Firestore.firestore().settings
        settings.host = "\(host):8080"
        settings.isSSLEnabled = false
        settings.cacheSettings = MemoryCacheSettings()
        Firestore.firestore().settings = settings
        #endif
        #if canImport(FirebaseFunctions)
        Functions.functions(region: "asia-south1").useEmulator(withHost: host, port: 5001)
        #endif
        #if canImport(FirebaseDatabase)
        Database.database().useEmulator(withHost: host, port: 9000)
        #endif
        #if canImport(FirebaseStorage)
        Storage.storage().useEmulator(withHost: host, port: 9199)
        #endif
        Log.app.info("Firebase configured for emulator at \(host, privacy: .public)")
    }
}
#endif
