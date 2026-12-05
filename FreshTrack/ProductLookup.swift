import Foundation
import SwiftData

/// A barcode you've saved before, with the name, spot and shelf life *you* chose,
/// so scanning the same product again fills everything in instantly (no internet needed).
@Model
final class KnownProduct {
    @Attribute(.unique) var barcode: String = ""
    var name: String = ""
    var locationRaw: String = StorageLocation.fridge.rawValue
    var shelfDays: Int = 7

    init(barcode: String, name: String, location: StorageLocation, shelfDays: Int) {
        self.barcode = barcode
        self.name = name
        self.locationRaw = location.rawValue
        self.shelfDays = shelfDays
    }

    var location: StorageLocation { StorageLocation(rawValue: locationRaw) ?? .fridge }

    /// Key for a receipt line (e.g. "receipt:GV WHL MLK"), so receipt fixes are remembered too.
    static func receiptKey(_ normalizedLine: String) -> String { "receipt:" + normalizedLine }

    static func find(key: String, in context: ModelContext) -> KnownProduct? {
        let descriptor = FetchDescriptor<KnownProduct>(predicate: #Predicate { $0.barcode == key })
        return try? context.fetch(descriptor).first
    }

    /// Insert or update what you chose for this barcode / receipt line.
    static func remember(key: String, name: String, location: StorageLocation, shelfDays: Int, in context: ModelContext) {
        if let existing = find(key: key, in: context) {
            existing.name = name
            existing.locationRaw = location.rawValue
            existing.shelfDays = shelfDays
        } else {
            context.insert(KnownProduct(barcode: key, name: name, location: location, shelfDays: shelfDays))
        }
    }
}

/// Looks up a product name from the free Open Food Facts database.
/// Only the barcode number is sent.
enum ProductLookup {
    struct Info {
        let name: String
        /// Category words (e.g. "dairies yogurts"), used as a fallback for shelf-life guesses.
        let categories: String
    }

    static func fetch(barcode: String) async -> Info? {
        guard barcode.allSatisfy(\.isNumber),
              let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(barcode).json?fields=product_name,generic_name,brands,categories_tags")
        else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("FreshTrack/1.0 (personal iOS app)", forHTTPHeaderField: "User-Agent")

        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let response = try? JSONDecoder().decode(Response.self, from: data),
              response.status == 1,
              let product = response.product
        else { return nil }

        let candidates = [product.product_name, product.generic_name, product.brands]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let name = candidates.first(where: { !$0.isEmpty }) else { return nil }

        let categories = (product.categories_tags ?? [])
            .map { tag in
                let word = tag.split(separator: ":", maxSplits: 1).last.map(String.init) ?? tag
                return word.replacingOccurrences(of: "-", with: " ")
            }
            .joined(separator: " ")

        return Info(name: name, categories: categories)
    }

    private struct Response: Decodable {
        let status: Int?
        let product: Product?
    }

    private struct Product: Decodable {
        let product_name: String?
        let generic_name: String?
        let brands: String?
        let categories_tags: [String]?
    }
}
