import SwiftUI

/// The tab bar: Market, Portfolio, History, Settings. Trade opens as a sheet from Market.
struct RootView: View {
    let container: AppContainer

    var body: some View {
        Group {
            switch container.services {
            case .success(let services):
                AppTabs(container: container, services: services)
                    .task { await container.start() }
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

    init(container: AppContainer, services: AppServices) {
        self.container = container
        self.services = services
        _market = State(initialValue: container.makeMarketViewModel(services))
        _portfolio = State(initialValue: container.makePortfolioViewModel(services))
        _history = State(initialValue: container.makeHistoryViewModel(services))
        _settings = State(initialValue: container.makeSettingsViewModel(services))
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
    }
}
