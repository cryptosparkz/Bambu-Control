import Foundation
@preconcurrency import UserNotifications

final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    @MainActor var onOpen: (() -> Void)?

    @MainActor func start() {
        UNUserNotificationCenter.current().delegate = self
    }

    @MainActor func request() {
        guard AlertKind.allCases.contains(where: Self.enabled) else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func enabled(_ event: AlertKind) -> Bool {
        UserDefaults.standard.object(forKey: event.key) as? Bool ?? true
    }

    @MainActor func post(_ events: [AlertKind], slot: Slot, status: PrinterStatus?) {
        for event in events where Self.enabled(event) {
            let content = UNMutableNotificationContent()
            content.title = "\(slot.rawValue)  ·  \(event.label)"
            content.body = event.notificationBody(for: status)
            content.threadIdentifier = slot.rawValue
            content.sound = .default
            let id = "\(slot.rawValue).\(event.rawValue)"
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            Task { @MainActor [weak self] in self?.onOpen?() }
        }
        completionHandler()
    }
}
