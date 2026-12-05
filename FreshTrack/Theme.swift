import SwiftUI

/// The "shelf tag" look: pale celery ground, ink text, compressed numbers like
/// price labels, monospace dates like a receipt.
enum FT {
    static let bg = Color(hex: 0xEEF0EA)
    static let ink = Color(hex: 0x17201B)
    static let ink2 = Color(hex: 0x4A544D)
    static let ink3 = Color(hex: 0x5B655E)
    static let card = Color.white
    static let line = Color(hex: 0xDCE0D6)
    static let chipLine = Color(hex: 0xCFD5C9)
    static let track = Color(hex: 0xE3E7DE)
    static let tomato = Color(hex: 0xC2410C)
    static let mustard = Color(hex: 0xE8B931)
    static let leaf = Color(hex: 0x2F7D4E)
    static let night = Color(hex: 0x1E2A23)

    /// Big condensed numbers and headlines.
    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .heavy).width(.compressed)
    }

    /// Receipt-style labels, dates and units.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// Small uppercase monospace label ("WHERE", "GOOD FOR").
struct MonoLabel: View {
    let text: String
    var color: Color = FT.ink2

    init(_ text: String, color: Color = FT.ink2) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text.uppercased())
            .font(FT.mono(11))
            .tracking(0.9)
            .foregroundStyle(color)
    }
}

/// Round outlined button used for − / + and icon actions.
struct RoundButton: View {
    let systemImage: String
    var size: CGFloat = 44
    var fill: Color = FT.card
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(FT.ink)
                .frame(width: size, height: size)
                .background(fill, in: Circle())
                .overlay(Circle().stroke(FT.chipLine, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Full-width mustard pill used for the main action on each screen.
struct PrimaryButton: View {
    let title: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(FT.ink)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(FT.mustard.opacity(enabled ? 1 : 0.45), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

extension View {
    /// List row with no chrome, so the List looks like a plain scrolling page.
    func ftRow(top: CGFloat = 4, bottom: CGFloat = 4, horizontal: CGFloat = 20) -> some View {
        self
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: top, leading: horizontal, bottom: bottom, trailing: horizontal))
    }
}
