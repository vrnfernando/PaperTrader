import SwiftUI

/// Shared colors, spacing and shapes.
enum Theme {
    enum Spacing {
        static let xSmall: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
        static let xLarge: CGFloat = 24
    }

    static let cornerRadius: CGFloat = 24
    static let minimumTapTarget: CGFloat = 44

    /// The system's accessible green and red, which adapt to Increase Contrast.
    static let up = Color(uiColor: .systemGreen)
    static let down = Color(uiColor: .systemRed)
    static let bitcoin = Color(red: 0.97, green: 0.58, blue: 0.10)

    static func color(for direction: PriceDirection) -> Color {
        switch direction {
        case .up: up
        case .down: down
        case .flat: .secondary
        }
    }
}

/// Direction of a change. Never shown by color alone: pair it with `glyph`.
enum PriceDirection: Hashable, Sendable {
    case up
    case down
    case flat

    init(_ change: Decimal) {
        self = change > 0 ? .up : (change < 0 ? .down : .flat)
    }

    init(from old: Price?, to new: Price) {
        guard let old else { self = .flat; return }
        self.init(new.value - old.value)
    }

    var glyph: String {
        switch self {
        case .up: "▲"
        case .down: "▼"
        case .flat: "■"
        }
    }

    var spokenWord: String {
        switch self {
        case .up: String(localized: "up")
        case .down: String(localized: "down")
        case .flat: String(localized: "unchanged")
        }
    }
}

extension EnvironmentValues {
    /// `false` turns off purely decorative motion (background drift, price flash, skeleton pulse)
    /// on top of Reduce Motion. UI tests set it so the app settles between steps.
    @Entry var allowsDecorativeMotion = true
}
