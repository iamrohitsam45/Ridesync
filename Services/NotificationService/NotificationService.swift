import Foundation
import UIKit
import UserNotifications

/// Local + remote notification plumbing. Remote (FCM/APNs) delivery requires Firebase + APNs configuration.
@MainActor
final class NotificationService: NSObject {
    private(set) var isAuthorized = false

    func requestAuthorization() async {
        let center = UNUserNotificationCenter.current()
        do {
            isAuthorized = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            if isAuthorized { UIApplication.shared.registerForRemoteNotifications() }
        } catch {
            Log.app.error("Notification authorization failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Local banner for ride status changes while the app is backgrounded. No PII beyond place names.
    func postLocal(title: String, body: String, identifier: String) {
        guard isAuthorized, UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
