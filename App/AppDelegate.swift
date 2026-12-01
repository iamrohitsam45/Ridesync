import UIKit
import UserNotifications
#if canImport(FirebaseCore)
import FirebaseCore
#endif
#if canImport(FirebaseMessaging)
import FirebaseMessaging
#endif
#if canImport(FirebaseAuth)
import FirebaseAuth
#endif
#if canImport(FirebaseFirestore)
import FirebaseFirestore
#endif

/// Handles APNs/FCM registration. In Demo mode Firebase is never configured, so these paths are inert.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        #if canImport(FirebaseMessaging) && canImport(FirebaseCore)
        if FirebaseAppIsConfigured.value {
            Messaging.messaging().apnsToken = deviceToken
            Task { await Self.storeFCMToken() }
        }
        #endif
    }

    #if canImport(FirebaseMessaging) && canImport(FirebaseAuth) && canImport(FirebaseFirestore)
    /// Stores the FCM token on the user document (rules allow only the `fcmTokens` field to be self-updated).
    static func storeFCMToken() async {
        guard let uid = Auth.auth().currentUser?.uid, let token = try? await Messaging.messaging().token() else { return }
        try? await Firestore.firestore().collection("users").document(uid).updateData(["fcmTokens": FieldValue.arrayUnion([token])])
    }
    #endif

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

#if canImport(FirebaseCore)
enum FirebaseAppIsConfigured {
    static var value: Bool { FirebaseApp.app() != nil }
}
#endif
