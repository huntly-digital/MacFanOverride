import CoolingApp
import Foundation
import UserNotifications

/// UNUserNotificationCenter behind the model's `Notifier` port; also the center's delegate.
final class LiveNotifier: NSObject, Notifier, UNUserNotificationCenterDelegate, @unchecked Sendable {
    /// Call at launch: the delegate is set there, not in init, so tests never touch the center.
    func install() { UNUserNotificationCenter.current().delegate = self }

    /// Without this macOS drops alerts while one of our windows is in front, e.g. Settings right after moving the slider.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func post(title: String, body: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    /// With `asking`, a first-run "not determined" state shows the permission prompt.
    func isBlocked(asking: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        if asking, status == .notDetermined {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            return !granted
        }
        return status == .denied
    }
}
