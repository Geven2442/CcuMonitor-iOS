import SwiftUI

/// Shared colours (same palette as the Android version).
enum Palette {
    static let bgTop = Color(hex: 0x12151C)
    static let bgBottom = Color(hex: 0x07080B)
    static let card = Color(hex: 0x171B23)
    static let cardStroke = Color(hex: 0x232835)
    static let track = Color(hex: 0x242A36)
    static let text = Color(hex: 0xF2F4F8)
    static let dim = Color(hex: 0x8A93A3)
    static let faint = Color(hex: 0x4A5263)
    static let accent = Color(hex: 0x2F7BFF)
    static let cyan = Color(hex: 0x2ED3F5)
    static let good = Color(hex: 0x3DDC84)
    static let warn = Color(hex: 0xFFB020)
    static let bad = Color(hex: 0xFF4D4D)
    static let button = Color(hex: 0x232A37)

    static let background = LinearGradient(colors: [bgTop, bgBottom], startPoint: .top, endPoint: .bottom)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// Rounded dark card used everywhere.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Palette.cardStroke, lineWidth: 1))
    }
}

/// Horizontal progress bar with a gradient fill.
struct Bar: View {
    var value: Double
    var colors: [Color] = [Palette.cyan, Palette.good]
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, g.size.width * CGFloat(max(0, min(1, value)))))
                    .opacity(value > 0 ? 1 : 0)
            }
        }
        .frame(height: height)
    }
}

struct PillButtonStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(Palette.text)
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(primary
                          ? AnyShapeStyle(LinearGradient(colors: [Palette.accent, Color(hex: 0x1E5BD8)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Palette.button))
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension Text {
    func number(_ size: CGFloat, _ color: Color = Palette.text) -> some View {
        self.font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundColor(color)
    }
}

struct SectionLabel: View {
    var text: String
    var body: some View {
        Text(text).font(.system(size: 14)).foregroundColor(Palette.dim)
    }
}
