import CloudKit
import SwiftUI
import SwiftData
import UserNotifications

/// One store shared by the UI and the notification buttons.
enum Store {
    static let container: ModelContainer = {
        // Stays on the phone: KitchenSync does the iCloud syncing and sharing itself.
        // (Without .none, SwiftData would try its own private-only iCloud sync.)
        let configuration = ModelConfiguration(cloudKitDatabase: .none)
        do { return try ModelContainer(for: FoodItem.self, KnownProduct.self, configurations: configuration) }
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
        application.registerForRemoteNotifications() // silent pushes when the other phone changes something
        return true
    }

    /// A scene delegate is the only place iOS delivers accepted iCloud share invites.
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    nonisolated func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        await KitchenSync.shared.fetchNow()
        return .newData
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
                try? context.save()
                KitchenSync.shared.changed(item)
            } else {
                context.delete(item)
                try? context.save()
                KitchenSync.shared.deleted(uid)
            }
            Reminders.refresh(context)
        }
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    /// Invite tapped while the app was closed.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            Task { @MainActor in await KitchenSync.shared.accept(metadata) }
        }
    }

    /// Invite tapped while the app was running.
    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        Task { @MainActor in await KitchenSync.shared.accept(metadata) }
    }
}
