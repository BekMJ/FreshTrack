import Foundation
import UIKit
import Vision

/// One grocery line found on a receipt, ready for you to review.
struct ReceiptLine: Identifiable {
    let id = UUID()
    /// What was printed, e.g. "BNLS SKNLS CHKN BRST 7.84".
    let raw: String
    /// Normalized printed text, used to remember your fixes for next time.
    let key: String
    var name: String
    var location: StorageLocation
    var days: Int
    var quantity: Int
    var include: Bool
    /// false when the line looks like a non-food item (paper towels, soap…).
    var isFood: Bool
}

// MARK: - Text recognition (on-device)

enum ReceiptReader {
    /// Reads the photo with Apple's on-device text recognition and returns one string per printed row.
    static func rows(in image: UIImage) async -> [String] {
        guard let cgImage = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false // receipt abbreviations aren't words
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation)
            try? handler.perform([request])
            return groupIntoRows(request.results ?? [])
        }.value
    }

    /// Vision returns separate boxes for the name and the price on the same printed row.
    /// Stitch boxes with the same vertical position back into one row, left to right.
    static func groupIntoRows(_ observations: [VNRecognizedTextObservation]) -> [String] {
        let pieces = observations.compactMap { obs -> (box: CGRect, text: String)? in
            guard let text = obs.topCandidates(1).first?.string else { return nil }
            return (obs.boundingBox, text)
        }
        .sorted { $0.box.midY > $1.box.midY } // Vision's origin is bottom-left

        var rows: [[(box: CGRect, text: String)]] = []
        for piece in pieces {
            if let anchor = rows.last?.first,
               abs(anchor.box.midY - piece.box.midY) < max(anchor.box.height, piece.box.height) * 0.6 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { row in
            row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: "  ")
        }
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

// MARK: - Turning receipt rows into groceries

enum ReceiptParser {
    /// `known` looks up a line you've corrected before (by its normalized text).
    static func parse(_ rows: [String], known: (String) -> KnownProduct?) -> [ReceiptLine] {
        var lines: [ReceiptLine] = []
        for row in rows {
            guard var line = parseRow(row) else { continue }
            if let remembered = known(line.key) {
                line.name = remembered.name
                line.location = remembered.location
                line.days = remembered.shelfDays
                line.include = true
                line.isFood = true
            }
            // Same product twice on the receipt → one line with a higher count.
            if let i = lines.firstIndex(where: { $0.key == line.key }) {
                lines[i].quantity += line.quantity
            } else {
                lines.append(line)
            }
        }
        return lines
    }

    static func parseRow(_ row: String) -> ReceiptLine? {
        let upper = row.uppercased()

        // Needs a price at the end ("3.48", "3.48 F", "$3.48") to be an item line.
        guard let priceRange = upper.range(of: #"-?\$?\d{1,4}[.,]\d{2}\s*[A-Z]{0,2}\s*$"#, options: .regularExpression)
        else { return nil }
        if upper[priceRange].hasPrefix("-") { return nil } // discounts / coupons

        var text = String(upper[..<priceRange.lowerBound])
        let tokens = tokenize(text)
        if tokens.contains(where: skipTokens.contains) { return nil }
        if skipPhrases.contains(where: { text.contains($0) }) { return nil }
        if text.contains("@") && (text.contains("/LB") || text.contains("/KG") || text.contains(" LB ")) { return nil }

        // "2 @ 1.99 MILK" or "2X MILK" → quantity 2.
        var quantity = 1
        if let m = text.range(of: #"^\s*(\d{1,2})\s*(@|X)\s+"#, options: .regularExpression) {
            quantity = Int(text[m].filter(\.isNumber)) ?? 1
            text.removeSubrange(m)
        }

        let words = tokenize(text).filter { !isCode($0) }
        guard words.joined().filter(\.isLetter).count >= 3 else { return nil }
        let key = words.joined(separator: " ")

        let name = readableName(from: words)
        let isFood = !words.contains(where: { word in nonFood.contains(where: { word.hasPrefix($0) }) })

        if isFood, let suggestion = ShelfLife.suggestion(for: name) {
            return ReceiptLine(raw: row.trimmingCharacters(in: .whitespaces), key: key, name: name,
                               location: suggestion.location, days: suggestion.days,
                               quantity: quantity, include: true, isFood: true)
        }
        // Unknown or non-food: listed but not ticked, so you decide.
        return ReceiptLine(raw: row.trimmingCharacters(in: .whitespaces), key: key, name: name,
                           location: .fridge, days: 7, quantity: quantity, include: false, isFood: isFood)
    }

    private static func tokenize(_ text: String) -> [String] {
        text.uppercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "." })
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            .filter { !$0.isEmpty }
    }

    /// Long digit runs are product codes, not names.
    private static func isCode(_ token: String) -> Bool {
        token.count >= 4 && token.allSatisfy(\.isNumber)
    }

    /// "GV WHL MLK GAL" → "Whole Milk"
    static func readableName(from words: [String]) -> String {
        var out: [String] = []
        for (i, word) in words.enumerated() {
            if i == 0 && storeBrands.contains(word) && words.count > 1 { continue }
            if dropWords.contains(word) { continue }
            if word.range(of: #"^\d+(\.\d+)?(OZ|0Z|LB|LBS|CT|PK|G|KG|ML|L|GAL|QT|PT|FL|RL|EA)$"#, options: .regularExpression) != nil { continue }
            if word.allSatisfy(\.isNumber) { continue }
            out.append(abbreviations[word] ?? word.capitalized)
        }
        let joined = out.joined(separator: " ")
        return joined.isEmpty ? words.joined(separator: " ").capitalized : joined
    }

    // MARK: Word lists

    private static let skipTokens: Set<String> = [
        "TOTAL", "SUBTOTAL", "TAX", "CHANGE", "CASH", "VISA", "MASTERCARD", "AMEX", "DISCOVER",
        "DEBIT", "CREDIT", "BALANCE", "SAVINGS", "SAVED", "THANK", "CASHIER", "TEL", "PHONE",
        "AUTH", "APPROVED", "CARD", "TERMINAL", "TRANS", "MEMBER", "REWARDS", "POINTS", "COUPON",
        "DISCOUNT", "TENDER", "TEND", "RECEIPT", "INVOICE", "SURVEY", "RETURN", "DEPOSIT", "FEE",
        "CRV", "VOID", "REFUND", "ROUNDING", "TIP", "GRATUITY", "SUBTTL", "TTL"
    ]
    private static let skipPhrases = ["YOU SAVED", "ITEMS SOLD", "SUB TOTAL", "THANK YOU", "WWW.", ".COM", "BAG FEE"]

    private static let nonFood = [
        "TWL", "TOWEL", "PPR", "PAPER", "TISSUE", "TP", "SOAP", "DETERG", "BLEACH", "SHAMPOO",
        "CONDITIONER", "FOIL", "BATTERY", "BATTERIES", "DIAPER", "WIPES", "CLNR", "CLEAN", "SPONGE",
        "BULB", "TOOTH", "RAZOR", "LOTION", "DEODOR", "TRASH", "NAPKIN", "PLATES", "VITAMIN"
    ]

    /// Store-brand prefixes printed before the product name.
    private static let storeBrands: Set<String> = ["GV", "KS", "MM", "PL", "TJ", "TJS", "SB", "HT", "365", "CB", "SIG", "KRO", "SE", "FL"]

    /// Size, grade and marketing words that don't help name the food.
    private static let dropWords: Set<String> = [
        "BNLS", "SKNLS", "SKLS", "ORG", "ORGANIC", "LG", "LRG", "SM", "MED", "XL", "FRSH", "FRESH",
        "NAT", "PLN", "GAL", "OZ", "LB", "LBS", "CT", "PK", "EA", "EACH", "BTL", "PKG", "FAM",
        "VAL", "PACK", "GRADE", "AA", "RL", "DOZ", "SEL", "CHC", "BLK", "SLCD", "SHRD"
    ]

    /// Common receipt abbreviations → readable words.
    static let abbreviations: [String: String] = [
        "CHKN": "Chicken", "CKN": "Chicken", "CHK": "Chicken", "BRST": "Breast", "BRS": "Breast",
        "THGH": "Thighs", "THG": "Thighs", "WNGS": "Wings", "WHL": "Whole", "MLK": "Milk",
        "SPNCH": "Spinach", "SPIN": "Spinach", "YGRT": "Yogurt", "YOG": "Yogurt", "YGT": "Yogurt",
        "GRK": "Greek", "SRDGH": "Sourdough", "SRDO": "Sourdough", "BRD": "Bread", "WHT": "Wheat",
        "STRWB": "Strawberries", "STRWBRY": "Strawberries", "STRAW": "Strawberries",
        "BLUEB": "Blueberries", "BLBRY": "Blueberries", "RASP": "Raspberries", "RSPB": "Raspberries",
        "BNNA": "Bananas", "BAN": "Bananas", "BANAN": "Bananas", "TOM": "Tomatoes", "TMT": "Tomatoes",
        "TOMS": "Tomatoes", "LETT": "Lettuce", "LTC": "Lettuce", "ROM": "Romaine", "CHS": "Cheese",
        "CHSE": "Cheese", "CHDR": "Cheddar", "CHED": "Cheddar", "MOZZ": "Mozzarella", "PARM": "Parmesan",
        "BTR": "Butter", "BUTR": "Butter", "CRM": "Cream", "SR": "Sour", "GRND": "Ground", "GRD": "Ground",
        "BF": "Beef", "TRKY": "Turkey", "TKY": "Turkey", "SLMN": "Salmon", "SHRMP": "Shrimp",
        "AVO": "Avocado", "AVOC": "Avocado", "APL": "Apples", "APPL": "Apples", "POT": "Potatoes",
        "POTS": "Potatoes", "ONN": "Onions", "ONIO": "Onions", "CUC": "Cucumber", "CUKE": "Cucumber",
        "BRCL": "Broccoli", "BROC": "Broccoli", "MSHRM": "Mushrooms", "MUSH": "Mushrooms",
        "CARR": "Carrots", "CRT": "Carrots", "CEL": "Celery", "GRP": "Grapes", "GRPS": "Grapes",
        "OJ": "Orange Juice", "JCE": "Juice", "JC": "Juice", "HUMM": "Hummus", "BGL": "Bagels",
        "TORT": "Tortillas", "EGG": "Eggs", "EGGS": "Eggs", "HAM": "Ham", "BCN": "Bacon",
        "SAUS": "Sausage", "PEP": "Pepper", "PEPR": "Pepper", "GRN": "Green", "RED": "Red",
        "BBY": "Baby", "BABY": "Baby", "ZUCC": "Zucchini", "CAUL": "Cauliflower", "KLE": "Kale",
        "CILN": "Cilantro", "BSL": "Basil", "LMN": "Lemons", "LIM": "Limes", "PCH": "Peaches",
        "FRZ": "Frozen", "FZN": "Frozen", "IC": "Ice Cream", "ICECRM": "Ice Cream"
    ]
}
