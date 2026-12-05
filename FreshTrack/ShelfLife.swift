import Foundation

/// Rough shelf-life guesses so adding an item is one word + Save.
/// First matching keyword wins, so more specific entries come first.
enum ShelfLife {
    struct Suggestion {
        let days: Int
        let location: StorageLocation
    }

    static let freezerDays = 90

    private static let table: [([String], Int, StorageLocation)] = [
        (["ice cream", "frozen"], 60, .freezer),
        (["eggplant"], 5, .fridge),
        (["peanut butter", "jam", "honey"], 90, .pantry),
        (["milk"], 7, .fridge),
        (["cream", "half and half"], 7, .fridge),
        (["yogurt", "yoghurt"], 14, .fridge),
        (["egg"], 28, .fridge),
        (["butter"], 30, .fridge),
        (["cheese", "cheddar", "mozzarella", "parmesan", "feta"], 21, .fridge),
        (["ground beef", "ground turkey", "mince"], 2, .fridge),
        (["chicken", "turkey"], 2, .fridge),
        (["fish", "salmon", "shrimp", "seafood"], 2, .fridge),
        (["bacon", "ham", "deli", "sausage", "hot dog"], 7, .fridge),
        (["beef", "steak", "pork", "lamb"], 4, .fridge),
        (["tofu"], 5, .fridge),
        (["leftover"], 3, .fridge),
        (["lettuce", "romaine", "spinach", "salad", "greens", "kale", "cilantro", "basil", "herb"], 5, .fridge),
        (["berr"], 4, .fridge),
        (["broccoli", "cauliflower", "zucchini", "mushroom", "bell pepper", "cucumber"], 5, .fridge),
        (["carrot", "celery", "cabbage"], 14, .fridge),
        (["pepper"], 7, .fridge),
        (["lemon", "lime", "orange"], 21, .fridge),
        (["apple"], 30, .fridge),
        (["grape"], 7, .fridge),
        (["juice"], 7, .fridge),
        (["hummus", "salsa", "dip"], 7, .fridge),
        (["kimchi"], 60, .fridge),
        (["avocado"], 4, .pantry),
        (["banana"], 5, .pantry),
        (["tomato"], 5, .pantry),
        (["bread", "tortilla", "bagel"], 5, .pantry),
        (["potato", "onion", "garlic"], 30, .pantry),
    ]

    static func suggestion(for name: String) -> Suggestion? {
        let lower = name.lowercased().trimmingCharacters(in: .whitespaces)
        guard lower.count >= 3 else { return nil }
        for (keywords, days, location) in table where keywords.contains(where: { lower.contains($0) }) {
            return Suggestion(days: days, location: location)
        }
        return nil
    }
}
