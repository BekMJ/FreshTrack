import Foundation
import SwiftData

enum StorageLocation: String, CaseIterable, Identifiable, Codable {
    case fridge, freezer, pantry

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .fridge: "refrigerator"
        case .freezer: "snowflake"
        case .pantry: "cabinet"
        }
    }
}

enum Freshness: Int, CaseIterable {
    case expired, soon, fresh

    /// Items with this many days left or fewer count as "use soon".
    static let soonThreshold = 3

    init(daysLeft: Int) {
        if daysLeft < 0 { self = .expired }
        else if daysLeft <= Freshness.soonThreshold { self = .soon }
        else { self = .fresh }
    }

    var title: String {
        switch self {
        case .expired: "Expired"
        case .soon: "Use soon"
        case .fresh: "Fresh"
        }
    }
}

@Model
final class FoodItem {
    var uid: UUID = UUID()
    var name: String = ""
    var locationRaw: String = StorageLocation.fridge.rawValue
    var quantity: Int = 1
    var expiresOn: Date = Date()
    var addedOn: Date = Date()
    var notes: String = ""
    /// CloudKit bookkeeping (record version), so edits from two phones merge cleanly.
    var ckSystemFields: Data? = nil

    init(name: String, location: StorageLocation, quantity: Int, expiresOn: Date, notes: String = "") {
        self.name = name
        self.locationRaw = location.rawValue
        self.quantity = quantity
        self.expiresOn = expiresOn
        self.notes = notes
    }

    var location: StorageLocation {
        get { StorageLocation(rawValue: locationRaw) ?? .fridge }
        set { locationRaw = newValue.rawValue }
    }

    func daysLeft(from today: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: today), to: cal.startOfDay(for: expiresOn)).day ?? 0
    }

    /// Shelf life from when it was added to when it expires, in days (at least 1).
    var totalDays: Int {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: addedOn), to: cal.startOfDay(for: expiresOn)).day ?? 1
        return max(1, days)
    }

    /// 1 = just bought, 0 = at or past its date.
    func remainingFraction(on today: Date) -> Double {
        min(1, max(0, Double(daysLeft(from: today)) / Double(totalDays)))
    }

    func freshness(on today: Date) -> Freshness {
        Freshness(daysLeft: daysLeft(from: today))
    }

    func expiryText(on today: Date) -> String {
        let days = daysLeft(from: today)
        switch days {
        case ..<(-1): return "Expired \(-days)d ago"
        case -1: return "Expired yesterday"
        case 0: return "Expires today"
        case 1: return "Tomorrow"
        default: return "\(days) days left"
        }
    }
}
