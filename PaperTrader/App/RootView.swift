import SwiftUI

/// Temporary root screen until the feature tabs land in Phase 6.
struct RootView: View {
    let environment: AppEnvironment

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "bitcoinsign.circle")
                .font(.system(size: 56))
                .accessibilityHidden(true)
            Text("PaperTrader")
                .font(.largeTitle.bold())
            Text(environment == .mock ? "Mock market data" : "Live market data")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("root.environment")
        }
        .padding()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("root.view")
    }
}

#Preview("Live") {
    RootView(environment: .live)
}

#Preview("Mock") {
    RootView(environment: .mock)
}
