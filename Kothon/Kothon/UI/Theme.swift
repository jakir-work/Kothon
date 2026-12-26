import AppKit
import SwiftUI

/// Kothon's look: calm, dark-first, serif display headings, one warm accent (PRD §4.1).
enum Theme {
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    static func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: a)
    }

    static let window = dynamic(light: hex(0xEDEBE7), dark: hex(0x18181A))
    static let panel = dynamic(light: hex(0xF9F8F6), dark: hex(0x212124))
    static let card = dynamic(light: hex(0xFFFFFF), dark: hex(0x2A2A2E))
    static let cardHover = dynamic(light: hex(0xF3F1ED), dark: hex(0x323237))
    static let stroke = dynamic(light: hex(0x000000, 0.08), dark: hex(0xFFFFFF, 0.07))
    static let text = dynamic(light: hex(0x1D1C1A), dark: hex(0xF2F1EE))
    static let secondary = dynamic(light: hex(0x6E6A64), dark: hex(0xA19E99))
    static let tertiary = dynamic(light: hex(0x9C978F), dark: hex(0x6F6C68))
    static let accent = Color(nsColor: hex(0xF2A541))
    static let accentInk = Color(nsColor: hex(0x2B1D07))
    /// Solid dark fill for the live-text bubble and the Polishing pill.
    static let pillFill = Color(nsColor: hex(0x1E1E1E))
    static let success = Color(nsColor: hex(0x5BC48A))
    static let danger = Color(nsColor: hex(0xE5675C))

    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .regular, design: .serif) }
    static let body = Font.system(size: 13)
    /// Bangla needs extra line height so conjuncts and vowel signs never clip.
    static let reading = Font.system(size: 14)
}

struct Card<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke))
    }
}

/// Settings row: title + subtitle on the left, control on the right.
struct SettingRow<Control: View>: View {
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var control: Control
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                if let subtitle {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
        }
        .padding(.vertical, 12)
    }
}

struct PillButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .foregroundStyle(prominent ? Theme.accentInk : Theme.text)
            .background(prominent ? Theme.accent : Theme.cardHover, in: Capsule())
            .overlay(Capsule().strokeBorder(prominent ? .clear : Theme.stroke))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct StatusDot: View {
    var ok: Bool
    var body: some View {
        Circle().fill(ok ? Theme.success : Theme.danger).frame(width: 7, height: 7)
    }
}
