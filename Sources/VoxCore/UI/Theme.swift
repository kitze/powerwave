import SwiftUI

public enum Theme {
    public static let bg0       = Color(hex: 0x0A0C10)
    public static let bg1       = Color(hex: 0x11141C)
    public static let bg2       = Color(hex: 0x171B26)
    public static let bg3       = Color(hex: 0x1F2534)
    public static let hairline  = Color(hex: 0x262D40)
    public static let text0     = Color(hex: 0xF3F5FA)
    public static let text1     = Color(hex: 0x98A2B8)
    public static let text2     = Color(hex: 0x626C84)

    public static let cyan      = Color(hex: 0x38BDF8)
    public static let emerald   = Color(hex: 0x34D399)
    public static let amber     = Color(hex: 0xFBBF24)
    public static let coral     = Color(hex: 0xF87171)
    public static let violet    = Color(hex: 0xA78BFA)

    public static let mono10 = Font.system(size: 10, weight: .medium, design: .monospaced)
    public static let mono11 = Font.system(size: 11, weight: .medium, design: .monospaced)
    public static let mono12 = Font.system(size: 12, weight: .semibold, design: .monospaced)
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }

    init(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0x38BDF8
        Scanner(string: cleaned).scanHexInt64(&int)
        self.init(hex: UInt32(int & 0xFFFFFF))
    }
}

public struct StudioSliderRow: View {
    let label: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let unit: String
    let decimals: Int
    let accent: Color

    public init(label: String, value: Binding<Float>, range: ClosedRange<Float>, unit: String = "", decimals: Int = 1, accent: Color = Theme.cyan) {
        self.label = label
        self._value = value
        self.range = range
        self.unit = unit
        self.decimals = decimals
        self.accent = accent
    }

    public var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Theme.text1)
                Spacer()
                Text(String(format: "%.\(decimals)f%@", value, unit))
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text0)
                    .monospacedDigit()
            }
            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { value = Float($0) }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound)
            )
            .tint(accent)
            .controlSize(.mini)
        }
    }
}

public struct ModuleCard<Content: View>: View {
    let title: String
    let enabled: Binding<Bool>?
    let accent: Color
    let badge: String?
    @ViewBuilder let content: () -> Content

    public init(title: String, enabled: Binding<Bool>? = nil, accent: Color = Theme.cyan, badge: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.enabled = enabled
        self.accent = accent
        self.badge = badge
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if let enabled = enabled {
                    Button(action: { enabled.wrappedValue.toggle() }) {
                        Circle()
                            .fill(enabled.wrappedValue ? accent : Theme.text2.opacity(0.35))
                            .frame(width: 8, height: 8)
                            .shadow(color: enabled.wrappedValue ? accent.opacity(0.6) : .clear, radius: 4)
                    }
                    .buttonStyle(.plain)
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor((enabled?.wrappedValue ?? true) ? Theme.text0 : Theme.text2)
                Spacer()
                if let badge = badge {
                    Text(badge)
                        .font(Theme.mono10)
                        .foregroundColor(accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(accent.opacity(0.14))
                        .cornerRadius(4)
                }
            }
            content()
                .opacity((enabled?.wrappedValue ?? true) ? 1.0 : 0.42)
        }
        .padding(10)
        .background(Theme.bg2)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline, lineWidth: 1))
        .cornerRadius(8)
    }
}
