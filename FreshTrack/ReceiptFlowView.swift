import SwiftUI
import SwiftData
import PhotosUI
import VisionKit

/// Photo of a receipt → checklist of groceries → added to the kitchen.
struct ReceiptFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    private enum Phase { case pick, reading, review, nothingFound }

    @State private var phase: Phase = .pick
    @State private var lines: [ReceiptLine] = []
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var preview: UIImage?

    private var selectedCount: Int { lines.filter { $0.include && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            topBar
            switch phase {
            case .pick: pickView
            case .reading: readingView
            case .review: reviewView
            case .nothingFound: nothingFoundView
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .background(FT.bg)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    await read([image])
                }
                photoItem = nil
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            DocumentCamera { images in
                showCamera = false
                Task { await read(images) }
            } onCancel: {
                showCamera = false
            }
            .ignoresSafeArea()
        }
    }

    private var topBar: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .font(.system(size: 16))
                .foregroundStyle(FT.ink)
                .frame(minWidth: 60, minHeight: 44, alignment: .leading)
            Spacer()
            MonoLabel("Receipt")
            Spacer()
            if phase == .review || phase == .nothingFound {
                Button("Retake") { phase = .pick; lines = [] }
                    .font(.system(size: 16))
                    .foregroundStyle(FT.ink)
                    .frame(minWidth: 60, minHeight: 44, alignment: .trailing)
            } else {
                Color.clear.frame(width: 60, height: 44)
            }
        }
    }

    // MARK: - Phases

    private var pickView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("SNAP YOUR RECEIPT")
                .font(FT.display(42))
                .foregroundStyle(FT.ink)
            Text("Lay it flat in good light. It's read on your phone. Nothing is uploaded.")
                .font(.system(size: 15))
                .foregroundStyle(FT.ink2)
            ReceiptIllustration()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            Spacer()
            if VNDocumentCameraViewController.isSupported {
                Button { showCamera = true } label: {
                    Label("Scan with camera", systemImage: "camera.viewfinder")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(FT.ink)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(FT.mustard, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label("Choose a photo", systemImage: "photo.on.rectangle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(FT.ink)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .overlay(Capsule().stroke(FT.ink, lineWidth: 1.5))
            }
            .padding(.bottom, 8)
        }
    }

    private var readingView: some View {
        VStack(spacing: 18) {
            Spacer()
            if let preview {
                Image(uiImage: preview)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .opacity(0.6)
            }
            ProgressView().controlSize(.large).tint(FT.ink)
            Text("READING RECEIPT…")
                .font(FT.mono(13))
                .tracking(1)
                .foregroundStyle(FT.ink2)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var reviewView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("FOUND \(lines.count) \(lines.count == 1 ? "LINE" : "LINES")")
                    .font(FT.display(40))
                    .foregroundStyle(FT.ink)
                Text("Ticked ones go in. Tap a name to fix it, or the days to change them. Fixes are remembered next time.")
                    .font(.system(size: 14))
                    .foregroundStyle(FT.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach($lines) { $line in
                        ReceiptLineRow(line: $line)
                        if line.id != lines.last?.id {
                            Line().stroke(FT.chipLine, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                .frame(height: 1)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(FT.card, in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 4, bottomTrailingRadius: 4, topTrailingRadius: 16, style: .continuous))
                .overlay(UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 4, bottomTrailingRadius: 4, topTrailingRadius: 16, style: .continuous).stroke(FT.line, lineWidth: 1))
            }
            .scrollDismissesKeyboard(.interactively)
            PrimaryButton(title: selectedCount == 1 ? "Add 1 item" : "Add \(selectedCount) items", enabled: selectedCount > 0, action: addSelected)
                .padding(.bottom, 8)
        }
    }

    private var nothingFoundView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("COULDN'T READ ANY ITEMS")
                .font(FT.display(40))
                .foregroundStyle(FT.ink)
            Text("Try again with the receipt flat, in bright light, and filling most of the photo. Crumpled or faded receipts are hard to read.")
                .font(.system(size: 15))
                .foregroundStyle(FT.ink2)
            Spacer()
            PrimaryButton(title: "Try again") { phase = .pick }
                .padding(.bottom, 8)
        }
    }

    // MARK: - Work

    @MainActor
    private func read(_ images: [UIImage]) async {
        guard !images.isEmpty else { return }
        preview = images.first
        phase = .reading
        var rows: [String] = []
        for image in images {
            rows += await ReceiptReader.rows(in: image)
        }
        let parsed = ReceiptParser.parse(rows) { key in
            KnownProduct.find(key: KnownProduct.receiptKey(key), in: context)
        }
        // Groceries first, then unknowns, then non-food.
        lines = parsed.sorted { rank($0) < rank($1) }
        phase = lines.isEmpty ? .nothingFound : .review
    }

    private func rank(_ line: ReceiptLine) -> Int {
        line.include ? 0 : (line.isFood ? 1 : 2)
    }

    private func addSelected() {
        var added: [FoodItem] = []
        for line in lines where line.include {
            let name = line.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            let item = FoodItem(name: name, location: line.location, quantity: line.quantity,
                                expiresOn: ItemEditView.date(daysFromNow: line.days))
            context.insert(item)
            added.append(item)
            KnownProduct.remember(key: KnownProduct.receiptKey(line.key), name: name,
                                  location: line.location, shelfDays: line.days, in: context)
        }
        try? context.save()
        added.forEach(KitchenSync.shared.changed)
        Reminders.refresh(context)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}

// MARK: - One receipt line

struct ReceiptLineRow: View {
    @Binding var line: ReceiptLine

    private var dayOptions: [Int] {
        Array(Set([1, 2, 3, 4, 5, 7, 10, 14, 21, 30, 60, 90, line.days])).sorted()
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { line.include.toggle() } label: {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(line.include ? FT.ink : FT.card)
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(line.include ? FT.ink : FT.ink3, lineWidth: 1.5))
                    .overlay {
                        if line.include {
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(FT.bg)
                        }
                    }
                    .frame(width: 24, height: 24)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, -10)
            .accessibilityLabel(line.include ? "Included" : "Not included")

            VStack(alignment: .leading, spacing: 1) {
                Text(line.raw)
                    .font(FT.mono(10, .medium))
                    .foregroundStyle(FT.ink3)
                    .lineLimit(1)
                TextField("Name", text: $line.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FT.ink)
                if !line.isFood && !line.include {
                    Text("LOOKS LIKE NOT FOOD")
                        .font(FT.mono(9))
                        .foregroundStyle(FT.ink3)
                } else if line.quantity > 1 {
                    Text("×\(line.quantity)")
                        .font(FT.mono(10))
                        .foregroundStyle(FT.ink2)
                }
            }

            Spacer(minLength: 4)

            Menu {
                Picker("Where", selection: $line.location) {
                    ForEach(StorageLocation.allCases) { loc in
                        Label(loc.title, systemImage: loc.symbol).tag(loc)
                    }
                }
                Picker("Good for", selection: $line.days) {
                    ForEach(dayOptions, id: \.self) { d in
                        Text(d == 1 ? "1 day" : "\(d) days").tag(d)
                    }
                }
            } label: {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("\(line.days)D")
                        .font(FT.display(22))
                        .foregroundStyle(FT.ink)
                    Text(line.location.title.uppercased())
                        .font(FT.mono(9))
                        .foregroundStyle(FT.ink2)
                }
                .frame(minWidth: 52, minHeight: 44, alignment: .trailing)
            }
        }
        .padding(.vertical, 4)
        .opacity(line.include ? 1 : 0.6)
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

/// Little drawn receipt with a torn bottom edge, for the empty "snap" screen.
private struct ReceiptIllustration: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(["GV WHL MLK GAL", "BNLS CHKN BRST", "BABY SPNCH 5OZ", "GRK YGRT PLN"], id: \.self) { row in
                HStack {
                    Text(row)
                    Spacer()
                    Text("0.00").opacity(0.4)
                }
            }
            Line().stroke(FT.ink3, style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(height: 1)
            HStack { Text("TOTAL"); Spacer(); Text("··.··").opacity(0.4) }
        }
        .font(FT.mono(12, .medium))
        .foregroundStyle(FT.ink2)
        .padding(18)
        .frame(width: 230)
        .background(FT.card, in: TornEdge())
        .rotationEffect(.degrees(-3))
        .shadow(color: FT.ink.opacity(0.08), radius: 12, y: 6)
        .accessibilityHidden(true)
    }
}

private struct TornEdge: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let tooth: CGFloat = 10
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        var x = rect.maxX
        var up = true
        while x > rect.minX {
            x = max(rect.minX, x - tooth)
            p.addLine(to: CGPoint(x: x, y: rect.maxY - (up ? 6 : 0)))
            up.toggle()
        }
        p.closeSubpath()
        return p
    }
}

// MARK: - Document camera (auto-crops receipts on a real iPhone)

struct DocumentCamera: UIViewControllerRepresentable {
    let onScan: ([UIImage]) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan, onCancel: onCancel) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onScan: ([UIImage]) -> Void
        let onCancel: () -> Void

        init(onScan: @escaping ([UIImage]) -> Void, onCancel: @escaping () -> Void) {
            self.onScan = onScan
            self.onCancel = onCancel
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            onScan((0..<scan.pageCount).map { scan.imageOfPage(at: $0) })
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            onCancel()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            onCancel()
        }
    }
}
