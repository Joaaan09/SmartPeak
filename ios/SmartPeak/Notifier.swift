import BandProtocol
import Foundation
import TodayKit
import UserNotifications

/// Pone en iOS los avisos que decide TodayKit. Son locales: no sale nada del móvil.
@MainActor
enum Notifier {
    static func refresh(reading: BandSnapshot?, stepsGoal: Int, askPermission: Bool) async {
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined, askPermission {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            status = await center.notificationSettings().authorizationStatus
        }

        var alerts = Settings.alerts
        let actions = alerts.update(
            reading: reading, stepsGoal: stepsGoal, signingExpires: signingExpires,
            canNotify: status == .authorized, now: Date()
        )
        Settings.alerts = alerts

        for action in actions {
            let id = action.kind.rawValue
            guard let notice = action.notice else {
                center.removePendingNotificationRequests(withIdentifiers: [id])
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.body = notice.body
            content.sound = .default
            let trigger = notice.date.map {
                UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false)
            }
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    /// Sin el archivo (simulador, tienda) no hay caducidad que avisar.
    private static var signingExpires: Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        return SigningProfile.expirationDate(in: data)
    }
}
