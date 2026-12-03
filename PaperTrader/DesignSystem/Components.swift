import SwiftUI

// MARK: - Buttons

/// Buy / Sell style: prominent Liquid Glass on iOS 26, a bordered prominent button before.
struct TradeButtonModifier: ViewModifier {
    let tint: Color

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.buttonStyle(.glassProminent).tint(tint)
        } else {
            content.buttonStyle(.borderedProminent).tint(tint)
        }
    }
}

/// Secondary actions: plain Liquid Glass on iOS 26, bordered before.
struct SecondaryButtonModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

extension View {
    func tradeButtonStyle(tint: Color) -> some View { modifier(TradeButtonModifier(tint: tint)) }
    func secondaryButtonStyle() -> some View { modifier(SecondaryButtonModifier()) }
}

// MARK: - Price flash

/// Briefly tints the background green or red when `value` changes. Off with Reduce Motion.
struct PriceFlashModifier<Value: Equatable>: ViewModifier {
    let value: Value
    let direction: PriceDirection

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.allowsDecorativeMotion) private var allowsDecorativeMotion
    @State private var flashOpacity = 0.0

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.color(for: direction).opacity(flashOpacity))
                    .padding(-4)
            )
            .onChange(of: value) {
                guard !reduceMotion, allowsDecorativeMotion, direction != .flat else { return }
                flashOpacity = 0.35
                withAnimation(.easeOut(duration: 0.6)) { flashOpacity = 0 }
            }
    }
}

extension View {
    func priceFlash(_ value: some Equatable, direction: PriceDirection) -> some View {
        modifier(PriceFlashModifier(value: value, direction: direction))
    }
}

// MARK: - Change badge

/// `▲ +2.15%`, colored, with the glyph so color is never the only signal.
struct ChangeBadge: View {
    let percent: Decimal

    var body: some View {
        let direction = PriceDirection(percent)
        Text(verbatim: "\(direction.glyph) \(Formatters.percent(percent))")
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(Theme.color(for: direction))
            .accessibilityLabel(String(localized: "24-hour change \(direction.spokenWord) \(Formatters.percent(abs(percent)))"))
    }
}

// MARK: - Connection pill

struct ConnectionStatusPill: View {
    let state: StreamConnectionState

    var body: some View {
        HStack(spacing: Theme.Spacing.xSmall) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.vertical, Theme.Spacing.xSmall)
        .glassContainer(cornerRadius: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Connection: \(title)"))
        .accessibilityIdentifier("market.connection")
    }

    private var title: String {
        switch state {
        case .idle: String(localized: "Paused")
        case .connecting: String(localized: "Connecting")
        case .connected: String(localized: "Live")
        case .reconnecting(let attempt): String(localized: "Reconnecting (\(attempt))")
        case .offline: String(localized: "Offline")
        }
    }

    private var color: Color {
        switch state {
        case .connected: Theme.up
        case .connecting, .reconnecting: .orange
        case .idle, .offline: Theme.down
        }
    }
}

// MARK: - Toast

/// A short message that slides in from the top and hides itself.
struct ToastModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let message {
                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, Theme.Spacing.large)
                    .padding(.vertical, Theme.Spacing.medium)
                    .glassContainer(cornerRadius: 20)
                    .padding(.top, Theme.Spacing.small)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityIdentifier("toast")
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation { self.message = nil }
                    }
            }
        }
        .animation(.spring(duration: 0.35), value: message)
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View { modifier(ToastModifier(message: message)) }
}

// MARK: - Labeled value

/// A caption over a monospaced value, used in headers and cards.
struct LabeledValue: View {
    let title: String
    let value: String
    var valueColor: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

/// A full-width banner, e.g. for offline or stale data.
struct StatusBanner: View {
    let systemImage: String
    let text: String
    var tint: Color = .orange

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.footnote.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.medium)
            .glassContainer(cornerRadius: 16, tint: tint)
            .accessibilityElement(children: .combine)
    }
}
