import SwiftUI

/// The one place that decides how a glass surface looks (ADR-013).
///
/// iOS 26+: Liquid Glass. Earlier: an ultra-thin material with a hairline stroke and soft shadow.
/// Reduce Transparency: a solid elevated surface on every version.
struct GlassContainerModifier: ViewModifier {
    var cornerRadius: CGFloat = Theme.cornerRadius
    var tint: Color?
    var isInteractive = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            content
                .background(Color(uiColor: .secondarySystemBackground), in: shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        } else if #available(iOS 26, *) {
            content.glassEffect(glass, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.15), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
        }
    }

    @available(iOS 26, *)
    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint.opacity(0.35)) }
        if isInteractive { glass = glass.interactive() }
        return glass
    }
}

extension View {
    /// Wraps the view in the app's glass surface.
    func glassContainer(cornerRadius: CGFloat = Theme.cornerRadius, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassContainerModifier(cornerRadius: cornerRadius, tint: tint, isInteractive: interactive))
    }
}

/// A padded glass card.
struct GlassCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(Theme.Spacing.large)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassContainer()
    }
}

/// Groups glass elements so they blend and morph together on iOS 26.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = Theme.Spacing.medium
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// A slowly drifting dark gradient behind the glass, so the blur has something to show.
/// Still when Reduce Motion is on.
struct AppBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.allowsDecorativeMotion) private var allowsDecorativeMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isStill = reduceMotion || !allowsDecorativeMotion
        TimelineView(.animation(minimumInterval: 1 / 15, paused: isStill)) { context in
            let phase = isStill ? 0 : context.date.timeIntervalSinceReferenceDate / 12
            LinearGradient(
                colors: colors,
                startPoint: UnitPoint(x: 0.5 + 0.5 * cos(phase), y: 0),
                endPoint: UnitPoint(x: 0.5 - 0.5 * cos(phase), y: 1)
            )
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var colors: [Color] {
        colorScheme == .dark
            ? [
                Color(red: 0.05, green: 0.07, blue: 0.14),
                Color(red: 0.13, green: 0.07, blue: 0.20),
                Color(red: 0.02, green: 0.12, blue: 0.14)
            ]
            : [
                Color(red: 0.90, green: 0.93, blue: 0.98),
                Color(red: 0.97, green: 0.92, blue: 0.88),
                Color(red: 0.88, green: 0.95, blue: 0.94)
            ]
    }
}
