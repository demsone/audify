import SwiftUI

enum AudifyTheme {
    static let canvas = Color(red: 0.055, green: 0.063, blue: 0.09)
    static let sidebar = Color(red: 0.072, green: 0.08, blue: 0.115)
    static let surface = Color(red: 0.09, green: 0.102, blue: 0.145)
    static let raised = Color(red: 0.115, green: 0.13, blue: 0.18)
    static let signal = Color(red: 0.39, green: 0.45, blue: 1.0)
    static let violet = Color(red: 0.62, green: 0.39, blue: 0.98)
    static let coral = Color(red: 1.0, green: 0.38, blue: 0.42)
    static let mint = Color(red: 0.28, green: 0.86, blue: 0.7)
    static let ink = Color.white.opacity(0.94)
    static let secondary = Color.white.opacity(0.56)
    static let line = Color.white.opacity(0.09)
}

struct PanelModifier: ViewModifier {
    var padding: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(AudifyTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(AudifyTheme.line, lineWidth: 1)
            }
    }
}

extension View {
    func audifyPanel(padding: CGFloat = 18) -> some View { modifier(PanelModifier(padding: padding)) }
}

struct SectionHeading: View {
    let title: String
    var detail: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13, weight: .semibold, design: .rounded))
            if let detail { Text(detail).font(.caption).foregroundStyle(AudifyTheme.secondary) }
        }
    }
}

struct StatusPill: View {
    let text: String
    var color: Color = AudifyTheme.mint
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.caption2.weight(.semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(color.opacity(0.11), in: Capsule())
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = AudifyTheme.signal
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? 1 : 0.5)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(color.opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.35), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .foregroundStyle(.white)
    }
}
