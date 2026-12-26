import SwiftUI
import UIKit
import UserNotifications

@main
struct SmartPeakApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(model: delegate.model)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { delegate.model.becomeActive() }
                }
        }
    }
}

/// El modelo se crea al arrancar, también cuando iOS abre la app en segundo plano por la pulsera: sin pantalla.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = BandModel()

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// Con la app delante, iOS no enseña el aviso si no se le pide.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
