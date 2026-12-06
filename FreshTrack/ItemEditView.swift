import SwiftUI
import SwiftData

struct ItemEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    let item: FoodItem?
    /// Open the camera right away (from the main screen's Scan button).
    let startWithScanner: Bool

    @State private var name: String
    @State private var location: StorageLocation
    @State private var quantity: Int
    @State private var expiresOn: Date
    @State private var notes: String
    /// While true, the expiry date / location follow the shelf-life guess.
    /// Flipped off as soon as you pick them yourself.
    @State private var autoDate: Bool
    @State private var autoLocation: Bool
    @State private var hint: String?
    @FocusState private var nameFocused: Bool

    // Barcode scanning
    @State private var showScanner = false
    @State private var barcode: String?
    @State private var scanStatus: ScanStatus?
    @State private var scannedCategories = ""

    private enum ScanStatus: Equatable {
        case lookingUp
        case remembered
        case found
        case notFound
    }

    private static let quickPicks: [(String, Int)] = [("3d", 3), ("1 wk", 7), ("2 wk", 14), ("1 mo", 30)]

    init(item: FoodItem?, defaultLocation: StorageLocation = .fridge, startWithScanner: Bool = false) {
        self.item = item
        self.startWithScanner = startWithScanner
        _name = State(initialValue: item?.name ?? "")
        _location = State(initialValue: item?.location ?? defaultLocation)
        _quantity = State(initialValue: item?.quantity ?? 1)
        let defaultDays = defaultLocation == .freezer ? ShelfLife.freezerDays : 7
        _expiresOn = State(initialValue: item?.expiresOn ?? Self.date(daysFromNow: defaultDays))
        _notes = State(initialValue: item?.notes ?? "")
        _autoDate = State(initialValue: item == nil)
        _autoLocation = State(initialValue: item == nil && defaultLocation == .fridge)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var daysLeft: Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: cal.startOfDay(for: expiresOn)).day ?? 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                topBar
                nameSection
                whereSection
                goodForCard
                if let hint {
                    Text(hint)
                        .font(.system(size: 13))
                        .foregroundStyle(FT.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                quantityRow
                TextField("Add a note (optional)", text: $notes, axis: .vertical)
                    .font(.system(size: 15))
                    .padding(14)
                    .background(FT.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(FT.line, lineWidth: 1))
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(FT.bg)
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(title: saveTitle, enabled: !trimmedName.isEmpty, action: save)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 8)
                .background(FT.bg)
        }
        .onChange(of: name) { _, _ in applySuggestion() }
        .sheet(isPresented: $showScanner) {
            BarcodeScannerSheet { code in handleScanned(code) }
        }
        .task {
            guard item == nil else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if startWithScanner {
                showScanner = true
            } else {
                nameFocused = true
            }
        }
    }

    private var saveTitle: String {
        item == nil ? "Put it in the \(location.title.lowercased())" : "Save changes"
    }

    // MARK: - Sections

    private var topBar: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .font(.system(size: 16))
                .foregroundStyle(FT.ink)
                .frame(minWidth: 60, minHeight: 44, alignment: .leading)
            Spacer()
            MonoLabel(item == nil ? "New item" : "Edit item")
            Spacer()
            if let item {
                Button("Delete") {
                    let uid = item.uid
                    context.delete(item)
                    try? context.save()
                    KitchenSync.shared.deleted(uid)
                    Reminders.refresh(context)
                    dismiss()
                }
                .font(.system(size: 16))
                .foregroundStyle(FT.tomato)
                .frame(minWidth: 60, minHeight: 44, alignment: .trailing)
            } else {
                Color.clear.frame(width: 60, height: 44)
            }
        }
    }

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            MonoLabel("What is it")
            TextField("e.g. Milk", text: $name)
                .font(FT.display(40))
                .foregroundStyle(FT.ink)
                .textInputAutocapitalization(.words)
                .focused($nameFocused)
                .submitLabel(.done)
                .padding(.bottom, 4)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(FT.ink).frame(height: 2)
                }
            if item == nil {
                Button {
                    nameFocused = false
                    showScanner = true
                } label: {
                    Label(barcode == nil ? "Scan barcode instead" : "Scan again", systemImage: "barcode.viewfinder")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(FT.ink)
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .overlay(Capsule().strokeBorder(FT.ink3, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
                if let scanStatus { scanStatusLine(scanStatus) }
            }
        }
    }

    private func scanStatusLine(_ status: ScanStatus) -> some View {
        HStack(spacing: 8) {
            switch status {
            case .lookingUp:
                ProgressView().controlSize(.small)
                Text("Looking up \(barcode ?? "")…")
            case .remembered:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(FT.leaf)
                Text("Filled in from last time you saved this")
            case .found:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(FT.leaf)
                Text("Found it. Check the date on the package.")
            case .notFound:
                Image(systemName: "questionmark.circle.fill").foregroundStyle(FT.tomato)
                Text("Not in the database. Type a name; it'll be remembered.")
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(FT.ink2)
    }

    private var whereSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonoLabel("Where")
            HStack(spacing: 8) {
                ForEach(StorageLocation.allCases) { loc in
                    let selected = loc == location
                    Button { locationBinding.wrappedValue = loc } label: {
                        VStack(spacing: 6) {
                            Image(systemName: loc.symbol)
                                .font(.system(size: 22, weight: .medium))
                            Text(loc.title)
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(selected ? FT.bg : FT.ink)
                        .frame(maxWidth: .infinity, minHeight: 84)
                        .background(selected ? FT.ink : FT.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(selected ? FT.ink : FT.chipLine, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private var goodForCard: some View {
        VStack(spacing: 6) {
            HStack {
                MonoLabel("Good for")
                Spacer()
            }
            HStack {
                RoundButton(systemImage: "minus", size: 48, fill: FT.bg, label: "One day less") { shiftDays(-1) }
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(abs(daysLeft))")
                        .font(FT.display(72))
                        .contentTransition(.numericText())
                    Text(dayUnit)
                        .font(FT.mono(13))
                }
                .foregroundStyle(daysLeft < 0 ? FT.tomato : FT.ink)
                Spacer()
                RoundButton(systemImage: "plus", size: 48, fill: FT.bg, label: "One day more") { shiftDays(1) }
            }
            DatePicker("Expires", selection: dateBinding, displayedComponents: .date)
                .labelsHidden()
                .tint(FT.ink)
            HStack(spacing: 6) {
                ForEach(Self.quickPicks, id: \.1) { label, days in
                    Button {
                        autoDate = false
                        withAnimation { expiresOn = Self.date(daysFromNow: days) }
                    } label: {
                        Text(label)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(FT.ink)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(FT.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(FT.chipLine, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 6)
        }
        .padding(16)
        .background(FT.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(FT.line, lineWidth: 1))
    }

    private var dayUnit: String {
        switch daysLeft {
        case ..<(-1): return "DAYS OVER"
        case -1: return "DAY OVER"
        case 0: return "TODAY"
        case 1: return "DAY"
        default: return "DAYS"
        }
    }

    private var quantityRow: some View {
        HStack {
            Text("How many")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(FT.ink)
            Spacer()
            RoundButton(systemImage: "minus", label: "Fewer") { if quantity > 1 { quantity -= 1 } }
            Text("\(quantity)")
                .font(FT.display(28))
                .foregroundStyle(FT.ink)
                .frame(minWidth: 36)
            RoundButton(systemImage: "plus", label: "More") { if quantity < 99 { quantity += 1 } }
        }
    }

    private func shiftDays(_ delta: Int) {
        let target = daysLeft + delta
        if item == nil && target < 0 { return }
        autoDate = false
        withAnimation {
            expiresOn = Calendar.current.date(byAdding: .day, value: delta, to: expiresOn) ?? expiresOn
        }
    }

    // MARK: - Barcode

    private func handleScanned(_ code: String) {
        barcode = code
        scannedCategories = ""

        let descriptor = FetchDescriptor<KnownProduct>(predicate: #Predicate { $0.barcode == code })
        if let known = try? context.fetch(descriptor).first {
            autoDate = false
            autoLocation = false
            name = known.name
            location = known.location
            expiresOn = Self.date(daysFromNow: known.shelfDays)
            hint = "Last time you gave it \(known.shelfDays) days in the \(known.location.title.lowercased())."
            scanStatus = .remembered
            return
        }

        scanStatus = .lookingUp
        Task {
            let info = await ProductLookup.fetch(barcode: code)
            guard barcode == code else { return }
            if let info {
                scannedCategories = info.categories
                name = info.name
                applySuggestion()
                scanStatus = .found
            } else {
                scanStatus = .notFound
                nameFocused = true
            }
        }
    }

    // MARK: - Bindings that remember you overrode the guess

    private var dateBinding: Binding<Date> {
        Binding(get: { expiresOn }, set: { autoDate = false; expiresOn = $0 })
    }

    private var locationBinding: Binding<StorageLocation> {
        Binding(get: { location }, set: { newValue in
            autoLocation = false
            location = newValue
            applySuggestion()
        })
    }

    private func applySuggestion() {
        guard item == nil else { return }
        let suggestion = ShelfLife.suggestion(for: name) ?? ShelfLife.suggestion(for: scannedCategories)
        if let suggestion, autoLocation {
            location = suggestion.location
        }
        guard autoDate else { return }

        let days: Int
        if location == .freezer && suggestion?.location != .freezer {
            days = ShelfLife.freezerDays
            hint = "Frozen, so about 3 months. Change it if you know better."
        } else if let suggestion {
            days = suggestion.days
            hint = "Usually lasts about \(suggestion.days) days in the \(suggestion.location.title.lowercased()). Go by the package date if it says otherwise."
        } else {
            days = 7
            hint = nil
        }
        withAnimation { expiresOn = Self.date(daysFromNow: days) }
    }

    private func save() {
        let target: FoodItem
        if let item {
            target = item
        } else {
            target = FoodItem(name: trimmedName, location: location, quantity: quantity, expiresOn: expiresOn)
            context.insert(target)
        }
        target.name = trimmedName
        target.location = location
        target.quantity = quantity
        target.expiresOn = expiresOn
        target.notes = notes
        if let barcode {
            KnownProduct.remember(key: barcode, name: trimmedName, location: location,
                                  shelfDays: max(1, target.daysLeft(from: .now)), in: context)
        }
        try? context.save()
        KitchenSync.shared.changed(target)
        Reminders.refresh(context)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }

    static func date(daysFromNow days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: .now) ?? .now
    }
}
