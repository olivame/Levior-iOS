import SwiftUI

enum LeviorPalette {
    static let accent = Color(red: 0.0, green: 0.478, blue: 1.0)            // #007AFF Original Levior Cobalt
    static let accentSoft = Color(red: 0.0, green: 0.478, blue: 1.0).opacity(0.14)
    static let graphite = Color(red: 0.094, green: 0.102, blue: 0.118)      // #181A1E Floating Sphere
    static let ringGray = Color(red: 0.596, green: 0.635, blue: 0.702)      // #98A2B3 Coordinate Ring
    static let emerald = Color(red: 0.086, green: 0.639, blue: 0.290)       // #16A34A Running
    static let destructive = Color(red: 0.863, green: 0.149, blue: 0.149)   // #DC2626 Stop
    static let amber = Color(red: 0.851, green: 0.467, blue: 0.024)         // #D97706 Paused
}

/// Full-frame hit-testable button style with tactile press opacity (fixes SwiftUI `.plain` SF Symbol stroke-only hit-testing).
struct LeviorTapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.62 : 1.0)
    }
}

/// Original "悬锚 (Levior)" brand emblem: floating graphite sphere + elliptical coordinate ring + cobalt anchor dot.
struct LeviorBrandEmblem: View {
    var size: CGFloat = 30
    var isDark: Bool = false

    var body: some View {
        let corner = size * 0.30
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(isDark ? Color(white: 0.16) : Color(red: 0.980, green: 0.984, blue: 0.988))
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 0.8)

            Canvas { context, canvasSize in
                let w = canvasSize.width
                let h = canvasSize.height
                let cx = w * 0.5

                // 1. Floating sphere ("悬")
                let sr = w * 0.174
                let sy = h * 0.345
                let sphereRect = CGRect(x: cx - sr, y: sy - sr, width: sr * 2, height: sr * 2)
                context.fill(
                    Path(ellipseIn: sphereRect),
                    with: .color(isDark ? Color(white: 0.94) : LeviorPalette.graphite)
                )

                // 2. Elliptical coordinate ring
                let rx = w * 0.36
                let ry = h * 0.115
                let ryCenter = h * 0.70
                let ringRect = CGRect(x: cx - rx, y: ryCenter - ry, width: rx * 2, height: ry * 2)
                context.stroke(
                    Path(ellipseIn: ringRect),
                    with: .color(isDark ? Color(red: 0.40, green: 0.45, blue: 0.54) : LeviorPalette.ringGray),
                    lineWidth: max(1.3, w * 0.042)
                )

                // 3. Cobalt anchor dot ("锚")
                let dr = w * 0.056
                let dotRect = CGRect(x: cx - dr, y: ryCenter - dr, width: dr * 2, height: dr * 2)
                context.fill(Path(ellipseIn: dotRect), with: .color(LeviorPalette.accent))
            }
            .frame(width: size * 0.76, height: size * 0.76)
        }
        .frame(width: size, height: size)
    }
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
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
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
