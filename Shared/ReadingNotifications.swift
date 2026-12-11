import Foundation
import UserNotifications

final class ReadingNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReadingNotifications()
    let center = UNUserNotificationCenter.current()
    var detected: (@MainActor (String, Date, Bool) -> Void)?

    func activate() { center.delegate = self }

    func authorize() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func isAuthorized() async -> Bool {
        let current = await center.notificationSettings().authorizationStatus
        return current == .authorized || current == .provisional
    }

    func add(_ probe: Probe) async throws {
        guard let date = probe.scheduledAt else { return }
        let delay = date.timeIntervalSinceNow
        guard delay > 0 else { return }
        let content = UNMutableNotificationContent()
        content.title = "阅读自查"
        content.body = "震动前，你的注意力在哪里？"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        try await center.add(UNNotificationRequest(identifier: probe.notificationID, content: content, trigger: trigger))
    }

    func cancel(_ ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func delivered() async -> [(String, Date)] {
        await center.deliveredNotifications().map { ($0.request.identifier, $0.date) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        let identifier = notification.request.identifier
        let date = notification.date
        Task { @MainActor in detected?(identifier, date, false) }
        completion([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completion: @escaping () -> Void) {
        let identifier = response.notification.request.identifier
        let date = response.notification.date
        let opened = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        Task { @MainActor in
            detected?(identifier, date, opened)
            completion()
        }
    }
}
