import SwiftUI

enum LeviorPalette {
    static let accent = Color(red: 0.145, green: 0.388, blue: 0.922)       // #2563EB Cobalt
    static let accentSoft = Color(red: 0.145, green: 0.388, blue: 0.922).opacity(0.15)
    static let emerald = Color(red: 0.086, green: 0.639, blue: 0.290)      // #16A34A Running
    static let destructive = Color(red: 0.863, green: 0.149, blue: 0.149)  // #DC2626 Stop
    static let amber = Color(red: 0.851, green: 0.467, blue: 0.024)        // #D97706 Paused
}

struct LeviorGlassCard<Content: View>: View {
    var glassEnabled: Bool = true
    var isDarkBackdrop: Bool = false
    var cornerRadius: CGFloat = 20
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .background {
                if glassEnabled {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(isDarkBackdrop ? Color(white: 0.12) : Color(white: 0.98))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isDarkBackdrop ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                        lineWidth: 0.8
                    )
            }
            .shadow(color: Color.black.opacity(isDarkBackdrop ? 0.28 : 0.10), radius: 10, x: 0, y: 4)
    }
}

struct LeviorStatusDot: View {
    let active: Bool
    let paused: Bool

    var body: some View {
        Circle()
            .fill(
                !active ? Color.secondary.opacity(0.45) :
                (paused ? LeviorPalette.amber : LeviorPalette.emerald)
            )
            .frame(width: 8, height: 8)
    }
}
