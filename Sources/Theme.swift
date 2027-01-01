import SwiftUI

enum AppTheme {
    static let accent = Color(red: 0.96, green: 0.30, blue: 0.36)
    static let accentDeep = Color(red: 0.64, green: 0.11, blue: 0.22)
    static let bg = Color(red: 0.055, green: 0.06, blue: 0.085)
    static let surface = Color(red: 0.10, green: 0.11, blue: 0.15)
}

struct GlassCardStyle: ViewModifier {
    var cornerRadius: CGFloat = 20
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.06), AppTheme.accent.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: Color.black.opacity(0.35), radius: 16, x: 0, y: 8)
    }
}

struct GlassPillStyle: ViewModifier {
    var active: Bool = false
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(
                Capsule()
                    .fill(active ? AnyShapeStyle(LinearGradient(colors: [AppTheme.accent, AppTheme.accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(.ultraThinMaterial))
            )
            .overlay(Capsule().stroke(Color.white.opacity(active ? 0.35 : 0.16), lineWidth: 0.8))
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 20) -> some View { modifier(GlassCardStyle(cornerRadius: cornerRadius)) }
    func glassPill(active: Bool = false) -> some View { modifier(GlassPillStyle(active: active)) }
}
