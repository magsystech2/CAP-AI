import UserNotifications
import UIKit

/// Tells the person that long work has finished while they were in another app. Made on this device, by this device.
@MainActor enum Notices {
    static let key = "notices.on"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) == nil || UserDefaults.standard.bool(forKey: key) }

    /// Asked for when several videos start, which is when it makes sense. The system only ever shows its question once.
    static func ask() { if isOn { Task { _ = await allowed() } } }

    static func allowed() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func post(_ title: String, _ text: String) {
        guard isOn, UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.sound) = (title, text, .default)
        // The same name each time, so a newer one takes the place of an old one.
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "linecut.work", content: content, trigger: nil))
    }

    static func clear() { UNUserNotificationCenter.current().removeAllDeliveredNotifications() }
}
