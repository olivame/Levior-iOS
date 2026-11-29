import SwiftUI
import UIKit

/// Exact Android Levior Design System palette (Ceramic White + Matte Graphite + Apple Cobalt).
enum LeviorPalette {
    // Light surface & ink tokens
    static let ceramicWhite = Color(red: 0.980, green: 0.984, blue: 0.988)        // #FAFBFC
    static let pureWhite = Color.white                                           // #FFFFFF
    static let hairlineLight = Color(red: 0.886, green: 0.910, blue: 0.941)     // #E2E8F0
    static let graphite = Color(red: 0.078, green: 0.090, blue: 0.114)          // #14171D
    static let deepInk = Color(red: 0.114, green: 0.137, blue: 0.180)           // #1D232E
    static let slateSecondary = Color(red: 0.278, green: 0.333, blue: 0.412)    // #475569
    static let glassSecondaryLight = Color(red: 0.243, green: 0.282, blue: 0.341) // #3E4857
    static let ringGray = Color(red: 0.580, green: 0.639, blue: 0.722)          // #94A3B8

    // Accent & semantic tokens
    static let cobaltLight = Color(red: 0.0, green: 0.478, blue: 1.0)           // #007AFF
    static let cobaltSoftLight = Color(red: 0.918, green: 0.953, blue: 1.0)     // #EAF3FF
    static let errorLight = Color(red: 0.863, green: 0.149, blue: 0.149)        // #DC2626

    // Dark surface & ink tokens
    static let darkSurface = Color(red: 0.078, green: 0.086, blue: 0.106)       // #14161B
    static let darkContainer = Color(red: 0.110, green: 0.125, blue: 0.157)     // #1C2028
    static let hairlineDark = Color(red: 0.165, green: 0.184, blue: 0.227)      // #2A2F3A
    static let darkOnSurface = Color(red: 0.957, green: 0.965, blue: 0.980)     // #F4F6FA
    static let darkSecondary = Color(red: 0.839, green: 0.871, blue: 0.910)     // #D6DEE8
    static let cobaltDark = Color(red: 0.231, green: 0.620, blue: 1.0)          // #3B9EFF
    static let cobaltSoftDark = Color(red: 0.075, green: 0.161, blue: 0.267)    // #132944
    static let errorDark = Color(red: 0.937, green: 0.267, blue: 0.267)         // #EF4444

    // Status helpers
    static let accent = cobaltLight
    static let accentSoft = cobaltSoftLight
    static let emerald = Color(red: 0.086, green: 0.639, blue: 0.290)           // #16A34A (route start)
    static let destructive = errorLight
    static let amber = Color(red: 0.961, green: 0.620, blue: 0.043)             // #F59E0B (paused)

    // Adaptive helpers matching Android `LocalLeviorColors`
    static func accent(isDark: Bool) -> Color { isDark ? cobaltDark : cobaltLight }
    static func accentSoft(isDark: Bool) -> Color { isDark ? cobaltSoftDark : cobaltSoftLight }
    static func ctaContainer(isDark: Bool) -> Color {
        isDark ? Color(red: 0.973, green: 0.980, blue: 0.988) : graphite        // #F8FAFC / #14171D
    }
    static func ctaContent(isDark: Bool) -> Color { isDark ? graphite : .white }
    static func stopContainer(isDark: Bool) -> Color { isDark ? errorDark : errorLight }
    static func primaryInk(isDark: Bool) -> Color { isDark ? darkOnSurface : deepInk }
    static func secondaryInk(isDark: Bool, glassHud: Bool = false) -> Color {
        if isDark { return darkSecondary }
        return glassHud ? glassSecondaryLight : slateSecondary
    }
    static func hairline(isDark: Bool, glassHud: Bool = false) -> Color {
        if isDark { return Color.white.opacity(glassHud ? 0.22 : 0.14) }
        return glassHud ? deepInk.opacity(0.12) : hairlineLight
    }
    static func pageBackground(isDark: Bool) -> Color { isDark ? darkSurface : ceramicWhite }
    static func cardSurface(isDark: Bool) -> Color { isDark ? darkContainer : pureWhite }
}

/// Full-frame hit-testable button style with tactile press opacity.
struct LeviorTapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.68 : 1.0)
    }
}

/// iOS 16-compatible insettable shape with selectable rounded corners (for flush-edge drawer & cards).
struct LeviorCornerShape: InsettableShape {
    var radius: CGFloat
    var corners: UIRectCorner = .allCorners
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> LeviorCornerShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let r = max(0, radius - insetAmount)
        let bezier = UIBezierPath(
            roundedRect: insetRect,
            byRoundingCorners: corners,
            cornerRadii: CGSize(width: r, height: r)
        )
        return Path(bezier.cgPath)
    }
}

/// Adaptive dark-backdrop text legibility shadow (matches Android `LeviorTheme.DarkTextShadow`).
struct LeviorGlassTextShadow: ViewModifier {
    let isDark: Bool
    func body(content: Content) -> some View {
        if isDark {
            content.shadow(color: Color.black.opacity(0.50), radius: 2, x: 0, y: 1)
        } else {
            content
        }
    }
}

extension View {
    func leviorGlassTextShadow(isDark: Bool) -> some View {
        modifier(LeviorGlassTextShadow(isDark: isDark))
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
                .fill(isDark ? LeviorPalette.darkContainer : LeviorPalette.ceramicWhite)
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(LeviorPalette.hairline(isDark: isDark), lineWidth: 1.0)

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
                    with: .color(isDark ? LeviorPalette.darkOnSurface : LeviorPalette.graphite)
                )

                // 2. Elliptical coordinate ring
                let rx = w * 0.36
                let ry = h * 0.115
                let ryCenter = h * 0.70
                let ringRect = CGRect(x: cx - rx, y: ryCenter - ry, width: rx * 2, height: ry * 2)
                context.stroke(
                    Path(ellipseIn: ringRect),
                    with: .color(isDark ? Color(red: 0.45, green: 0.51, blue: 0.60) : LeviorPalette.ringGray),
                    lineWidth: max(1.3, w * 0.042)
                )

                // 3. Cobalt anchor dot ("锚")
                let dr = w * 0.056
                let dotRect = CGRect(x: cx - dr, y: ryCenter - dr, width: dr * 2, height: dr * 2)
                context.fill(Path(ellipseIn: dotRect), with: .color(LeviorPalette.accent(isDark: isDark)))
            }
            .frame(width: size * 0.76, height: size * 0.76)
        }
        .frame(width: size, height: size)
    }
}

/// High-translucency frosted glass surface replicating Android `LeviorGlassSurface`
/// with luminous specular top-to-bottom border and matte fallback when disabled.
struct LeviorGlassCard<Content: View>: View {
    var glassEnabled: Bool = true
    var isDarkBackdrop: Bool = false
    var cornerRadius: CGFloat = 22
    var corners: UIRectCorner = .allCorners
    var showShadow: Bool = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        let shape = LeviorCornerShape(radius: cornerRadius, corners: corners)
        let borderGradient = LinearGradient(
            colors: glassEnabled
                ? (isDarkBackdrop
                    ? [Color.white.opacity(0.40), Color.white.opacity(0.14)]
                    : [Color.white.opacity(0.86), LeviorPalette.deepInk.opacity(0.12)])
                : [LeviorPalette.hairline(isDark: isDarkBackdrop), LeviorPalette.hairline(isDark: isDarkBackdrop)],
            startPoint: .top,
            endPoint: .bottom
        )

        content()
            .background {
                if glassEnabled {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        // Whisper-thin specular top sheen matching Android Haze liquid glass
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isDarkBackdrop ? 0.06 : 0.24),
                                    Color.clear
                                ],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                    }
                } else {
                    shape.fill(isDarkBackdrop ? LeviorPalette.darkSurface.opacity(0.97) : LeviorPalette.pureWhite.opacity(0.97))
                }
            }
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(borderGradient, lineWidth: 1.0)
                    .allowsHitTesting(false)
            }
            .shadow(
                color: showShadow ? Color.black.opacity(isDarkBackdrop ? 0.26 : 0.08) : .clear,
                radius: showShadow ? 10 : 0,
                x: 0,
                y: showShadow ? 4 : 0
            )
    }
}

/// Crisp white / dark container card with 1pt hairline border (matches Android `LeviorHairlineCard`).
struct LeviorHairlineCard<Content: View>: View {
    var isDark: Bool = false
    var cornerRadius: CGFloat = 18
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(LeviorPalette.cardSurface(isDark: isDark))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(LeviorPalette.hairline(isDark: isDark), lineWidth: 1.0)
                    .allowsHitTesting(false)
            )
    }
}

/// Breathing semantic status dot matching Android `LeviorStatusDot`:
/// Idle = RingGray (#94A3B8), Running = Cobalt (#007AFF / #3B9EFF) with gentle pulse, Paused = Amber (#F59E0B).
struct LeviorStatusDot: View {
    let active: Bool
    let paused: Bool
    var isDark: Bool = false
    var size: CGFloat = 9

    @State private var pulseExpanded: Bool = false

    private var baseColor: Color {
        if active && !paused { return LeviorPalette.accent(isDark: isDark) }
        if active && paused { return LeviorPalette.amber }
        return LeviorPalette.ringGray
    }

    var body: some View {
        ZStack {
            if active && !paused {
                Circle()
                    .fill(baseColor.opacity(pulseExpanded ? 0.0 : 0.42))
                    .frame(width: size * 2.1, height: size * 2.1)
                    .scaleEffect(pulseExpanded ? 1.0 : 0.55)
            }
            Circle()
                .fill(baseColor)
                .frame(width: size, height: size)
        }
        .frame(width: size * 2.0, height: size * 2.0)
        .onAppear {
            if active && !paused {
                withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) {
                    pulseExpanded = true
                }
            }
        }
        .onChange(of: active) { nowActive in
            pulseExpanded = false
            if nowActive && !paused {
                withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) {
                    pulseExpanded = true
                }
            }
        }
        .onChange(of: paused) { nowPaused in
            pulseExpanded = false
            if active && !nowPaused {
                withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) {
                    pulseExpanded = true
                }
            }
        }
    }
}
