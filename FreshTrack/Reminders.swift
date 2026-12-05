import Foundation
import SwiftData
import UIKit
import UserNotifications

/// Keys shared with AlertSettingsView's @AppStorage.
enum AlertKey {
    static let digestOn = "alerts.digestOn"         // morning heads-up
    static let digestMinutes = "alerts.digestMinutes" // minutes after midnight
    static let aheadDays = "alerts.aheadDays"       // 0 = off
    static let aheadMinutes = "alerts.aheadMinutes"
    static let expiredOn = "alerts.expiredOn"

    static let defaults: [String: Any] = [
        digestOn: true, digestMinutes: 9 * 60,
        aheadDays: 1, aheadMinutes: 18 * 60,
        expiredOn: true,
    ]

    /// Register once: re-registering posts a defaults-changed notice, which
    /// makes @AppStorage views redraw (and loop if they call plan()).
    static let registered: Void = UserDefaults.standard.register(defaults: defaults)
}

/// All "going bad" notifications. Everything is rebuilt from the current items
/// whenever something changes, so alerts never point at food you've already used.
enum Reminders {
    static let category = "FOOD_ITEM"
    enum Action {
        static let used = "USED"
        static let snooze = "SNOOZE"
        static let tossed = "TOSSED"
    }

    /// iOS keeps at most 64 pending local notifications per app.
    private static let maxPending = 60

    struct Planned {
        let id: String
        let date: Date
        let title: String
        let body: String
        /// Set when the alert is about one item, so its buttons can act on it.
        let uid: UUID?
    }

    private struct Snapshot {
        let uid: UUID
        let name: String
        let location: StorageLocation
        let expiryDay: Date
    }

    // MARK: - Setup

    static func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])
    }

    static func registerCategories() {
        _ = AlertKey.registered
        let used = UNNotificationAction(identifier: Action.used, title: "Used it", options: [])
        let snooze = UNNotificationAction(identifier: Action.snooze, title: "Still good, +2 days", options: [])
        let tossed = UNNotificationAction(identifier: Action.tossed, title: "Tossed it", options: [.destructive])
        let food = UNNotificationCategory(identifier: category, actions: [used, snooze, tossed],
                                          intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([food])
    }

    // MARK: - Rebuild

    @MainActor
    static func refresh(_ context: ModelContext) {
        let items = (try? context.fetch(FetchDescriptor<FoodItem>())) ?? []
        let planned = plan(for: items)
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let badge = items.filter { cal.startOfDay(for: $0.expiresOn) <= today }.count

        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        for p in planned {
            center.add(request(for: p, trigger: calendarTrigger(p.date)))
        }
        center.setBadgeCount(badge)
    }

    /// Everything that would be scheduled right now, soonest first.
    static func plan(for items: [FoodItem], now: Date = .now) -> [Planned] {
        _ = AlertKey.registered
        let defaults = UserDefaults.standard
        let digestOn = defaults.bool(forKey: AlertKey.digestOn)
        let digestMinutes = defaults.integer(forKey: AlertKey.digestMinutes)
        let aheadDays = defaults.integer(forKey: AlertKey.aheadDays)
        let aheadMinutes = defaults.integer(forKey: AlertKey.aheadMinutes)
        let expiredOn = defaults.bool(forKey: AlertKey.expiredOn)

        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let snaps = items.map {
            Snapshot(uid: $0.uid, name: $0.name, location: $0.location, expiryDay: cal.startOfDay(for: $0.expiresOn))
        }
        func at(_ minutes: Int, on day: Date) -> Date {
            cal.date(byAdding: .minute, value: minutes, to: day) ?? day
        }

        var out: [Planned] = []

        for s in snaps {
            // "Goes bad tomorrow": N days ahead, at your chosen time.
            if aheadDays > 0, let day = cal.date(byAdding: .day, value: -aheadDays, to: s.expiryDay) {
                let fire = at(aheadMinutes, on: day)
                if fire > now {
                    out.append(Planned(id: "ahead-\(s.uid)", date: fire,
                                       title: "\(s.name) goes bad \(aheadDays == 1 ? "tomorrow" : "in \(aheadDays) days")",
                                       body: aheadBody(s, days: aheadDays), uid: s.uid))
                }
            }
            // "Went bad yesterday": one nudge so it doesn't sit there forever.
            if expiredOn, let day = cal.date(byAdding: .day, value: 1, to: s.expiryDay) {
                let fire = at(digestMinutes, on: day)
                if fire > now {
                    out.append(Planned(id: "expired-\(s.uid)", date: fire,
                                       title: "\(s.name) went bad yesterday",
                                       body: "Still in the \(s.location.title.lowercased())? Toss it, or tap Still good if it's fine.",
                                       uid: s.uid))
                }
            }
        }

        // Morning heads-up for the next week: what to eat today and tomorrow.
        if digestOn {
            for offset in 0..<7 {
                guard let day = cal.date(byAdding: .day, value: offset, to: today),
                      let tomorrow = cal.date(byAdding: .day, value: 1, to: day) else { continue }
                let fire = at(digestMinutes, on: day)
                guard fire > now else { continue }
                let dueToday = snaps.filter { $0.expiryDay == day }
                let dueTomorrow = snaps.filter { $0.expiryDay == tomorrow }
                guard !dueToday.isEmpty || !dueTomorrow.isEmpty else { continue }
                let named = dueToday.map { "\($0.name) (today)" } + dueTomorrow.map { "\($0.name) (tomorrow)" }
                let shown = named.prefix(4).joined(separator: ", ")
                let more = named.count > 4 ? " +\(named.count - 4) more" : ""
                let title = dueToday.isEmpty
                    ? "Eat soon: \(dueTomorrow.count) \(dueTomorrow.count == 1 ? "thing goes" : "things go") bad tomorrow"
                    : "Use \(dueToday.count == 1 ? "this" : "these") up today"
                out.append(Planned(id: "digest-\(offset)", date: fire, title: title, body: shown + more,
                                   uid: named.count == 1 ? (dueToday.first ?? dueTomorrow.first)?.uid : nil))
            }
        }

        return Array(out.sorted { $0.date < $1.date }.prefix(maxPending))
    }

    private static func aheadBody(_ s: Snapshot, days: Int) -> String {
        let place = "It's in the \(s.location.title.lowercased())."
        switch days {
        case 1: return "\(place) Use it today or tomorrow."
        default: return "\(place) Plan a meal around it this week."
        }
    }

    // MARK: - Test

    /// Fires a real alert in a few seconds, about the most urgent item.
    @MainActor
    static func sendTest(_ context: ModelContext) {
        let items = (try? context.fetch(FetchDescriptor<FoodItem>(sortBy: [SortDescriptor(\.expiresOn)]))) ?? []
        let p: Planned
        if let item = items.first {
            let days = item.daysLeft(from: .now)
            let when = days < 0 ? "went bad \(-days) \(days == -1 ? "day" : "days") ago"
                : days == 0 ? "goes bad today"
                : days == 1 ? "goes bad tomorrow" : "goes bad in \(days) days"
            p = Planned(id: "test", date: .now, title: "\(item.name) \(when)",
                        body: "It's in the \(item.location.title.lowercased()). This is a test alert.", uid: item.uid)
        } else {
            p = Planned(id: "test", date: .now, title: "Alerts are working",
                        body: "Add some food and you'll hear about it before it goes bad.", uid: nil)
        }
        UNUserNotificationCenter.current()
            .add(request(for: p, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)))
    }

    // MARK: - Helpers

    private static func calendarTrigger(_ date: Date) -> UNNotificationTrigger {
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
    }

    private static func request(for p: Planned, trigger: UNNotificationTrigger) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = p.title
        content.body = p.body
        content.sound = .default
        content.threadIdentifier = "going-bad"
        if let uid = p.uid {
            content.categoryIdentifier = category
            content.userInfo = ["uid": uid.uuidString]
        }
        return UNNotificationRequest(identifier: p.id, content: content, trigger: trigger)
    }
}
