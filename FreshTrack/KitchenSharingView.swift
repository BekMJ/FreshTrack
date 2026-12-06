import SwiftUI

/// Invite someone to your kitchen, see who's in, or leave someone else's.
struct KitchenSharingView: View {
    @Environment(\.dismiss) private var dismiss
    private let sync = KitchenSync.shared

    private var joined: Bool { sync.mode != .own }
    private var shared: Bool { joined || sync.memberCount > 0 }

    private var headline: String {
        if joined { return sync.ownerName.map { "\($0)'s kitchen".uppercased() } ?? "SHARED KITCHEN" }
        return shared ? "SHARED KITCHEN" : "JUST YOU"
    }

    private var subtitle: String {
        if joined {
            return "You're in \(sync.ownerName ?? "someone")'s kitchen. Anything either of you adds, uses or tosses shows up on both phones."
        }
        if sync.memberCount > 0 {
            return "\(sync.memberCount == 1 ? "1 other person sees" : "\(sync.memberCount) other people see") and edits this list with you."
        }
        return "Invite someone and you'll both see and edit the same list, even on different Apple IDs."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Color.clear.frame(width: 60, height: 44)
                    Spacer()
                    MonoLabel("Kitchen")
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(FT.ink)
                        .frame(minWidth: 60, minHeight: 44, alignment: .trailing)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(headline)
                        .font(FT.display(40))
                        .foregroundStyle(FT.ink)
                    Text(subtitle)
                        .font(.system(size: 15))
                        .foregroundStyle(FT.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                statusCard

                if sync.status == .ready {
                    PrimaryButton(title: sync.isWorking ? "Opening…" : primaryTitle,
                                  enabled: !sync.isWorking) {
                        Task { await sync.presentSharing() }
                    }
                }

                if let error = sync.lastError {
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(FT.tomato)
                        .onTapGesture { sync.lastError = nil }
                }

                howItWorks
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 30)
        }
        .background(FT.bg)
        .task { sync.start() }
    }

    private var primaryTitle: String {
        if joined { return "People & leave" }
        return sync.memberCount > 0 ? "Manage people" : "Invite someone"
    }

    private var statusCard: some View {
        HStack(spacing: 12) {
            Image(systemName: statusSymbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(FT.ink)
                .frame(width: 40, height: 40)
                .background(FT.mustard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                MonoLabel("iCloud", color: .white.opacity(0.7))
                Text(statusText)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(FT.night, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var statusSymbol: String {
        switch sync.status {
        case .ready: "checkmark.icloud"
        case .starting: "icloud"
        case .noAccount, .failed: "exclamationmark.icloud"
        }
    }

    private var statusText: String {
        switch sync.status {
        case .starting:
            return "Connecting…"
        case .noAccount:
            return "Sign in to iCloud in the Settings app to sync and share."
        case .failed(let message):
            return "Couldn't reach iCloud: \(message)"
        case .ready:
            if let last = sync.lastSynced {
                return "Synced \(last.formatted(.relative(presentation: .named)))"
            }
            return "Connected. Your food is backed up to iCloud."
        }
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 12) {
            MonoLabel("How it works")
            step("1", "Tap Invite someone and send the link, by Messages for example.")
            step("2", "They tap it on their iPhone with FreshTrack installed. Their food merges into this list.")
            step("3", "From then on, changes show up on both phones within seconds. Each phone still sends its own alerts.")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FT.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(FT.line, lineWidth: 1))
    }

    private func step(_ number: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(number)
                .font(FT.display(22))
                .foregroundStyle(FT.ink)
                .frame(width: 18)
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(FT.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
