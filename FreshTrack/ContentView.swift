import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \FoodItem.expiresOn) private var items: [FoodItem]

    @State private var filter: StorageLocation?
    @State private var editing: FoodItem?
    @State private var sheet: Sheet?
    @State private var today = Date.now

    private enum Sheet: String, Identifiable {
        case add, scan, receipt, alerts, kitchen
        var id: String { rawValue }
    }

    private var visible: [FoodItem] {
        guard let filter else { return items }
        return items.filter { $0.location == filter }
    }
    private var urgent: [FoodItem] { visible.filter { $0.daysLeft(from: today) <= Freshness.soonThreshold } }
    private var rest: [FoodItem] { visible.filter { $0.daysLeft(from: today) > Freshness.soonThreshold } }

    var body: some View {
        ZStack(alignment: .bottom) {
            FT.bg.ignoresSafeArea()

            List {
                topBar.ftRow(top: 8)
                headline.ftRow(top: 6, bottom: 8)

                if !urgent.isEmpty {
                    urgentStrip.ftRow(top: 6, bottom: 10, horizontal: 0)
                }
                if !items.isEmpty {
                    filterChips.ftRow(top: 6, bottom: 6, horizontal: 0)
                } else {
                    EmptyKitchenCard().ftRow(top: 10)
                }
                if !rest.isEmpty {
                    MonoLabel(urgent.isEmpty ? "In your kitchen" : "Everything else")
                        .ftRow(top: 10, bottom: 2)
                    ForEach(rest) { item in
                        Button { editing = item } label: {
                            ShelfRow(item: item, today: today)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .leading) {
                            Button { remove(item) } label: { Label("Used it", systemImage: "checkmark") }
                                .tint(FT.leaf)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { remove(item) } label: { Label("Toss", systemImage: "trash") }
                        }
                        .ftRow()
                    }
                } else if !items.isEmpty && urgent.isEmpty {
                    Text("Nothing in the \(filter?.title.lowercased() ?? "kitchen") yet.")
                        .font(.subheadline)
                        .foregroundStyle(FT.ink3)
                        .ftRow(top: 16)
                }
                Color.clear.frame(height: 96).ftRow()
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)

            dock
        }
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .add: ItemEditView(item: nil, defaultLocation: filter ?? .fridge)
                case .scan: ItemEditView(item: nil, defaultLocation: filter ?? .fridge, startWithScanner: true)
                case .receipt: ReceiptFlowView()
                case .alerts: AlertSettingsView()
                case .kitchen: KitchenSharingView()
                }
            }
            .presentationBackground(FT.bg)
        }
        .sheet(item: $editing) { item in
            ItemEditView(item: item)
                .presentationBackground(FT.bg)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                today = .now
                Reminders.refresh(context)
                KitchenSync.shared.start()
                Task { await KitchenSync.shared.fetchNow() }
            }
        }
        .task {
            Reminders.refresh(context)
            KitchenSync.shared.start()
        }
    }

    // MARK: - Header

    private var topBar: some View {
        HStack {
            Text("\(today.formatted(.dateTime.weekday(.abbreviated).day(.twoDigits).month(.abbreviated))) · \(items.count) \(items.count == 1 ? "item" : "items")".uppercased())
                .font(FT.mono(12))
                .tracking(0.9)
                .foregroundStyle(FT.ink2)
            Spacer()
            HStack(spacing: 10) {
                RoundButton(systemImage: KitchenSync.shared.memberCount > 0 || KitchenSync.shared.mode != .own ? "person.2.fill" : "person.2",
                            label: "Share kitchen") { sheet = .kitchen }
                RoundButton(systemImage: "bell", label: "Alert settings") { sheet = .alerts }
            }
        }
    }

    private var headline: some View {
        let expired = visible.filter { $0.daysLeft(from: today) < 0 }.count
        let soon = urgent.count - expired
        let title: String
        let subtitle: String
        if items.isEmpty {
            title = "Fresh start"
            subtitle = "Nothing tracked yet."
        } else if !urgent.isEmpty {
            title = "Eat these first"
            if expired > 0 && soon > 0 {
                subtitle = "\(expired) past its date · \(soon) turning soon."
            } else if expired > 0 {
                subtitle = expired == 1 ? "1 thing is past its date." : "\(expired) things are past their date."
            } else {
                subtitle = soon == 1 ? "1 thing turns in the next 3 days." : "\(soon) things turn in the next 3 days."
            }
        } else {
            title = "All fresh"
            subtitle = "Nothing turns in the next 3 days."
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(FT.display(46))
                .foregroundStyle(FT.ink)
            Text(subtitle)
                .font(.system(size: 15))
                .foregroundStyle(FT.ink2)
        }
    }

    private var urgentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(urgent) { item in
                    Button { editing = item } label: {
                        UrgentCard(item: item, today: today)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button { remove(item) } label: { Label("Used it", systemImage: "checkmark") }
                        Button { snooze(item) } label: { Label("Still good, +2 days", systemImage: "clock.arrow.circlepath") }
                        Button(role: .destructive) { remove(item) } label: { Label("Tossed it", systemImage: "trash") }
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("All \(items.count)", selected: filter == nil) { filter = nil }
                ForEach(StorageLocation.allCases) { loc in
                    let count = items.filter { $0.location == loc }.count
                    chip("\(loc.title) \(count)", selected: filter == loc) { filter = loc }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? FT.bg : FT.ink)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(selected ? FT.ink : FT.card, in: Capsule())
                .overlay(Capsule().stroke(selected ? FT.ink : FT.chipLine, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom dock

    private var dock: some View {
        HStack(spacing: 4) {
            dockButton("Receipt", systemImage: "receipt") { sheet = .receipt }
            dockButton("Scan", systemImage: "barcode.viewfinder") { sheet = .scan }
            Spacer()
            Button { sheet = .add } label: {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(FT.ink)
                    .frame(width: 50, height: 50)
                    .background(FT.mustard, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add item")
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: 66)
        .background(FT.ink, in: Capsule())
        .shadow(color: FT.ink.opacity(0.25), radius: 18, y: 10)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }

    private func dockButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(FT.bg)
                .padding(.horizontal, 12)
                .frame(height: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private func remove(_ item: FoodItem) {
        let uid = item.uid
        context.delete(item)
        try? context.save()
        KitchenSync.shared.deleted(uid)
        Reminders.refresh(context)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func snooze(_ item: FoodItem) {
        item.expiresOn = Calendar.current.date(byAdding: .day, value: 2, to: item.expiresOn) ?? item.expiresOn
        try? context.save()
        KitchenSync.shared.changed(item)
        Reminders.refresh(context)
    }
}

// MARK: - Cards and rows

/// Big price-tag style card for things that turn within 3 days.
struct UrgentCard: View {
    let item: FoodItem
    let today: Date

    var body: some View {
        let days = item.daysLeft(from: today)
        let (bg, fg, border) = colors(days)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(abs(days))")
                    .font(FT.display(60))
                Text(unit(days))
                    .font(FT.mono(10))
                    .tracking(0.6)
            }
            Spacer(minLength: 4)
            Text(item.name)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(meta)
                .font(FT.mono(10, .medium))
                .tracking(0.4)
                .padding(.top, 3)
        }
        .foregroundStyle(fg)
        .padding(12)
        .frame(width: 124, height: 152, alignment: .leading)
        .background(bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(border, lineWidth: 1))
    }

    private var meta: String {
        let base = item.location.title.uppercased()
        return item.quantity > 1 ? "\(base) · ×\(item.quantity)" : base
    }

    private func unit(_ days: Int) -> String {
        switch days {
        case ..<(-1): return "DAYS OVER"
        case -1: return "DAY OVER"
        case 0: return "TODAY"
        case 1: return "DAY"
        default: return "DAYS"
        }
    }

    private func colors(_ days: Int) -> (Color, Color, Color) {
        switch days {
        case ..<0: return (FT.ink, .white, FT.ink)
        case 0: return (FT.tomato, .white, FT.tomato)
        case 1: return (FT.mustard, FT.ink, FT.mustard)
        default: return (FT.card, FT.ink, FT.chipLine)
        }
    }
}

/// Regular row: day-count tag, name, where, and a bar showing how much shelf life is left.
struct ShelfRow: View {
    let item: FoodItem
    let today: Date

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text("\(item.daysLeft(from: today))")
                    .font(FT.display(26))
                Text("DAYS")
                    .font(FT.mono(8))
                    .foregroundStyle(FT.ink2)
            }
            .foregroundStyle(FT.ink)
            .frame(width: 52, height: 48)
            .background(FT.bg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(FT.ink)
                    .lineLimit(1)
                Text(meta)
                    .font(.system(size: 12))
                    .foregroundStyle(FT.ink3)
            }
            Spacer(minLength: 8)
            ZStack(alignment: .leading) {
                Capsule().fill(FT.track)
                Capsule().fill(FT.leaf)
                    .frame(width: 44 * max(0.08, item.remainingFraction(on: today)))
            }
            .frame(width: 44, height: 6)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .background(FT.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(FT.line, lineWidth: 1))
        .contentShape(Rectangle())
    }

    private var meta: String {
        var parts = [item.location.title]
        if item.quantity > 1 { parts.append("×\(item.quantity)") }
        parts.append(item.expiresOn.formatted(.dateTime.month(.abbreviated).day()))
        return parts.joined(separator: " · ")
    }
}

/// First-run card explaining the three ways to add food.
struct EmptyKitchenCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            row("receipt", "Snap a receipt after shopping")
            row("barcode.viewfinder", "Scan a barcode on the package")
            row("plus", "Or tap + and type it in")
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FT.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(FT.line, lineWidth: 1))
    }

    private func row(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(FT.bg, in: Circle())
            Text(text)
                .font(.system(size: 15, weight: .medium))
        }
        .foregroundStyle(FT.ink)
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [FoodItem.self, KnownProduct.self], inMemory: true)
}
