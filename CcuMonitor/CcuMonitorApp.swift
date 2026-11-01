import SwiftUI
import UIKit
import UserNotifications
import ActivityKit

@main
struct CcuMonitorApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var manager = CcuManager.shared

    init() {
        Prefs.register()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(manager)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                manager.appActive = true
                if Prefs.bool(Prefs.monitorOn) { manager.start() }
            case .background:
                manager.appActive = false
            default:
                break
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Relaunched in the background for a Bluetooth event (the bike linked up): resume monitoring.
        if launchOptions?[.bluetoothCentrals] != nil {
            Prefs.register()
            CcuManager.shared.appActive = application.applicationState == .active
            if Prefs.bool(Prefs.monitorOn) { CcuManager.shared.start() }
        }
        return true
    }

    /// Swiping the app away ends monitoring like closing it: save the trip in progress and clear the
    /// Live Activity. The "monitoring on" setting is kept, so the next launch picks up again.
    func applicationWillTerminate(_ application: UIApplication) {
        CcuManager.shared.shutdown()
        for a in Activity<WarmUpAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
        // Give the Live Activity a moment to end before the process goes away.
        Thread.sleep(forTimeInterval: 0.5)
    }

    // Show alerts as banners even while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
