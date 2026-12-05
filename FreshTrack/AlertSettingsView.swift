import SwiftUI
import SwiftData
import UserNotifications

/// When and how FreshTrack warns you, with a preview of the next real alert.
struct AlertSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query private var items: [FoodItem]

    @AppStorage(AlertKey.digestOn) private var digestOn = true
    @AppStorage(AlertKey.digestMinutes) private var digestMinutes = 9 * 60
    @AppStorage(AlertKey.aheadDays) private var aheadDays = 1
    @AppStorage(AlertKey.aheadMinutes) private var aheadMinutes = 18 * 60
    @AppStorage(AlertKey.expiredOn) private var expiredOn = true

    @State private var status: UNAuthorizationStatus = .notDetermined
    @State private var testSent = false

    private var next: Reminders.Planned? { Reminders.plan(for: items).first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                topBar
                Text("GOING-BAD ALERTS")
                    .font(FT.display(40))
                    .foregroundStyle(FT.ink)
                if status == .denied { deniedCard }
                previewCard
                settingsCard
                Button {
                    Reminders.sendTest(context)
                    testSent = true
                } label: {
                    Label(testSent ? "Sent. Check in 3 seconds" : "Send a test alert",
                          systemImage: testSent ? "checkmark" : "bell.badge")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(FT.ink)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .overlay(Capsule().stroke(FT.ink, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                Text("Alerts have buttons: Used it, Still good (+2 days) and Tossed it. Long-press an alert to see them.")
                    .font(.system(size: 13))
                    .foregroundStyle(FT.ink2)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 30)
        }
        .background(FT.bg)
        .task { await loadStatus() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await loadStatus() } }
        }
        .onChange(of: digestOn) { reschedule() }
        .onChange(of: digestMinutes) { reschedule() }
        .onChange(of: aheadDays) { reschedule() }
        .onChange(of: aheadMinutes) { reschedule() }
        .onChange(of: expiredOn) { reschedule() }
    }

    private var topBar: some View {
        HStack {
            Color.clear.frame(width: 60, height: 44)
            Spacer()
            MonoLabel("Alerts")
            Spacer()
            Button("Done") { dismiss() }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(FT.ink)
                .frame(minWidth: 60, minHeight: 44, alignment: .trailing)
        }
    }

    // MARK: - Cards

    private var previewCard: some View {
        let next = self.next
        return VStack(alignment: .leading, spacing: 12) {
            if let next {
                MonoLabel("Next alert · " + next.date.formatted(.dateTime.weekday(.abbreviated).hour().minute()),
                          color: .white.opacity(0.7))
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(FT.mustard)
                        .frame(width: 34, height: 34)
                        .overlay(Image(systemName: "leaf.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(FT.ink))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("FRESHTRACK").font(FT.mono(10)).foregroundStyle(FT.ink3)
                            Spacer()
                            Text(next.date.formatted(.relative(presentation: .named)))
                                .font(.system(size: 11)).foregroundStyle(FT.ink3)
                        }
                        Text(next.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(FT.ink)
                        Text(next.body).font(.system(size: 14)).foregroundStyle(FT.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .background(.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                MonoLabel("Next alert", color: .white.opacity(0.7))
                Text(items.isEmpty ? "Nothing to warn you about yet. Add some food first."
                     : "Nothing is going bad soon. You'll hear from FreshTrack when something is.")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FT.night, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var settingsCard: some View {
        VStack(spacing: 0) {
            row(title: "Morning heads-up", detail: "What to eat today and tomorrow") {
                Toggle("", isOn: $digestOn).labelsHidden().tint(FT.leaf)
            }
            if digestOn {
                timeRow(label: "Every morning at", minutes: $digestMinutes)
            }
            divider
            row(title: "Warn me ahead", detail: "One alert per item before it goes bad") {
                Menu {
                    Picker("Warn me ahead", selection: $aheadDays) {
                        Text("Off").tag(0)
                        Text("1 day before").tag(1)
                        Text("2 days before").tag(2)
                        Text("3 days before").tag(3)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(aheadDays == 0 ? "Off" : "\(aheadDays)D")
                            .font(FT.display(22))
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(FT.ink)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                }
            }
            if aheadDays > 0 {
                timeRow(label: "At", minutes: $aheadMinutes)
            }
            divider
            row(title: "Expired nudge", detail: "The day after, if it's still on your list") {
                Toggle("", isOn: $expiredOn).labelsHidden().tint(FT.leaf)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(FT.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(FT.line, lineWidth: 1))
    }

    private var deniedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Notifications are off for FreshTrack")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(FT.ink)
            Text("Nothing below can reach you until you turn them on in Settings.")
                .font(.system(size: 14))
                .foregroundStyle(FT.ink2)
            Button {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text("Open Settings")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .background(FT.tomato, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FT.tomato.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Rows

    private func row<Control: View>(title: String, detail: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(FT.ink)
                Text(detail).font(.system(size: 13)).foregroundStyle(FT.ink2)
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.vertical, 10)
    }

    private func timeRow(label: String, minutes: Binding<Int>) -> some View {
        HStack {
            MonoLabel(label)
            Spacer()
            DatePicker(label, selection: dateBinding(minutes), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .tint(FT.ink)
        }
        .padding(.bottom, 10)
    }

    private var divider: some View {
        Rectangle().fill(FT.line).frame(height: 1)
    }

    private func dateBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding {
            Calendar.current.date(byAdding: .minute, value: minutes.wrappedValue,
                                  to: Calendar.current.startOfDay(for: .now)) ?? .now
        } set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            minutes.wrappedValue = (c.hour ?? 9) * 60 + (c.minute ?? 0)
        }
    }

    // MARK: - Work

    private func reschedule() {
        testSent = false
        Reminders.refresh(context)
    }

    private func loadStatus() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
