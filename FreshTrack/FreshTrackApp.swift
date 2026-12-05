import SwiftUI
import SwiftData
import UserNotifications

/// One store shared by the UI and the notification buttons.
enum Store {
    static let container: ModelContainer = {
        do { return try ModelContainer(for: FoodItem.self, KnownProduct.self) }
        catch { fatalError("Couldn't open the FreshTrack store: \(error)") }
    }()
}

@main
struct FreshTrackApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.light)
                .task { await Reminders.requestPermission() }
        }
        .modelContainer(Store.container)
    }
}

/// Handles the "Used it / Still good / Tossed it" buttons on alerts,
/// and shows alerts even while the app is open.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Reminders.registerCategories()
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        guard [Reminders.Action.used, Reminders.Action.tossed, Reminders.Action.snooze].contains(action),
              let raw = response.notification.request.content.userInfo["uid"] as? String,
              let uid = UUID(uuidString: raw) else { return }

        await MainActor.run {
            let context = Store.container.mainContext
            let descriptor = FetchDescriptor<FoodItem>(predicate: #Predicate { $0.uid == uid })
            guard let item = try? context.fetch(descriptor).first else { return }
            if action == Reminders.Action.snooze {
                let base = max(item.expiresOn, Calendar.current.startOfDay(for: .now))
                item.expiresOn = Calendar.current.date(byAdding: .day, value: 2, to: base) ?? base
            } else {
                context.delete(item)
            }
            try? context.save()
            Reminders.refresh(context)
        }
    }
}
