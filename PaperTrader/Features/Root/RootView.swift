import SwiftUI

/// The tab bar: Market, Portfolio, History, Settings. Trade opens as a sheet from Market.
struct RootView: View {
    let container: AppContainer

    var body: some View {
        Group {
            switch container.services {
            case .success(let services):
                AppTabs(container: container, services: services)
            case .failure:
                ContentUnavailableView(
                    String(localized: "PaperTrader can't open its data"),
                    systemImage: "externaldrive.badge.exclamationmark",
                    description: Text(String(
                        localized: "Restart the app. If this keeps happening, reinstalling resets your simulated account."
                    ))
                )
            }
        }
        .background(AppBackground())
    }
}

private struct AppTabs: View {
    let container: AppContainer
    let services: AppServices

    @State private var market: MarketViewModel
    @State private var portfolio: PortfolioViewModel
    @State private var history: HistoryViewModel
    @State private var settings: SettingsViewModel
    @State private var app: AppViewModel
    @Environment(\.scenePhase) private var scenePhase

    init(container: AppContainer, services: AppServices) {
        self.container = container
        self.services = services
        _market = State(initialValue: container.makeMarketViewModel(services))
        _portfolio = State(initialValue: container.makePortfolioViewModel(services))
        _history = State(initialValue: container.makeHistoryViewModel(services))
        _settings = State(initialValue: container.makeSettingsViewModel(services))
        _app = State(initialValue: container.makeAppViewModel(services))
    }

    var body: some View {
        TabView {
            NavigationStack {
                MarketView(model: market, makeTradeModel: { container.makeTradeViewModel(services) })
                    .background(AppBackground())
            }
            .tabItem { Label(String(localized: "Market"), systemImage: "chart.xyaxis.line") }
            NavigationStack { PortfolioView(model: portfolio).background(AppBackground()) }
                .tabItem { Label(String(localized: "Portfolio"), systemImage: "chart.pie") }
            NavigationStack { HistoryView(model: history).background(AppBackground()) }
                .tabItem { Label(String(localized: "History"), systemImage: "list.bullet.rectangle") }
            NavigationStack { SettingsView(model: settings).background(AppBackground()) }
                .tabItem { Label(String(localized: "Settings"), systemImage: "gearshape") }
        }
        .tint(Theme.bitcoin)
        .overlay {
            if app.lock != .unlocked {
                LockScreen(isAuthenticating: app.lock == .authenticating) { Task { await app.unlock() } }
            }
        }
        .alert(
            String(localized: "Your balances need attention"),
            isPresented: Binding(get: { app.recovery == .needed }, set: { _ in })
        ) {
            Button(String(localized: "Rebuild from history")) { Task { await app.rebuildFromLedger() } }
                .accessibilityIdentifier("recovery.rebuild")
            Button(String(localized: "Reset Account"), role: .destructive) { Task { await app.resetAfterMismatch() } }
                .accessibilityIdentifier("recovery.reset")
        } message: {
            Text(String(
                localized: "Your saved balances don't match their security check. They may have been changed outside the app."
            ))
        }
        .toast($app.message)
        .task { await app.launch() }
        .onChange(of: scenePhase) { _, phase in
            Task { await app.handle(AppPhase(phase)) }
        }
    }
}

extension AppPhase {
    init(_ phase: ScenePhase) {
        switch phase {
        case .active: self = .active
        case .background: self = .background
        default: self = .inactive
        }
    }
}

/// Covers the app until the owner unlocks it.
struct LockScreen: View {
    let isAuthenticating: Bool
    let onUnlock: () -> Void

    var body: some View {
        VStack(spacing: Theme.Spacing.large) {
            Image(systemName: "lock.fill")
                .font(.system(size: 48, weight: .semibold))
                .foregroundStyle(Theme.bitcoin)
                .accessibilityHidden(true)
            Text(String(localized: "PaperTrader is locked")).font(.title2.bold())
            Button(action: onUnlock) {
                Text(String(localized: "Unlock")).font(.headline).frame(minWidth: 160, minHeight: Theme.minimumTapTarget)
            }
            .tradeButtonStyle(tint: Theme.bitcoin)
            .disabled(isAuthenticating)
            .accessibilityIdentifier("lock.unlock")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lock.screen")
    }
}

#if DEBUG
#Preview("Locked") {
    LockScreen(isAuthenticating: false) {}
}
#endif
