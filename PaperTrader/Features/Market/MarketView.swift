import SwiftUI

/// The Market tab. Owns its view model and opens the trade sheet.
struct MarketView: View {
    @State var model: MarketViewModel
    let makeTradeModel: @MainActor () -> TradeViewModel

    @State private var tradeModel: TradeViewModel?

    var body: some View {
        MarketContent(
            price: model.price,
            direction: model.priceDirection,
            stats: model.stats,
            connection: model.connection,
            interval: model.interval,
            chartState: model.chartState,
            onSelectInterval: { model.select($0) },
            onRetry: { model.retryChart() },
            onTrade: { tradeModel = makeTradeModel() }
        )
        .task { await model.run() }
        .sheet(item: $tradeModel) { tradeModel in
            TradeSheet(model: tradeModel)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

extension TradeViewModel: Identifiable {
    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
}

/// The Market screen for given values, so every state can be previewed.
struct MarketContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let price: Price?
    let direction: PriceDirection
    let stats: MarketStats?
    let connection: StreamConnectionState
    let interval: CandleInterval
    let chartState: MarketViewModel.ChartState
    var onSelectInterval: (CandleInterval) -> Void = { _ in }
    var onRetry: () -> Void = {}
    var onTrade: () -> Void = {}

    @State private var isFollowingLatest = true
    @State private var selectedCandle: Candle?

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.large) {
                header
                banners
                intervalPicker
                chartCard
            }
            .padding(Theme.Spacing.large)
        }
        .safeAreaInset(edge: .bottom) { tradeButton }
        .navigationTitle(String(localized: "Market"))
        .onChange(of: interval) {
            isFollowingLatest = true
            selectedCandle = nil
        }
    }

    // MARK: Header

    private var header: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
                HStack {
                    Label("BTC/USD", systemImage: "bitcoinsign.circle.fill")
                        .font(.headline)
                        .foregroundStyle(Theme.bitcoin)
                    Spacer()
                    ConnectionStatusPill(state: connection)
                }
                Text(price.map { Formatters.usd($0) } ?? "—")
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .priceFlash(price, direction: direction)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .accessibilityLabel(priceAccessibilityLabel)
                    .accessibilityIdentifier("market.price")
                if let stats {
                    ChangeBadge(percent: stats.priceChangePercent)
                    ViewThatFits {
                        HStack(spacing: Theme.Spacing.xLarge) { statValues(stats) }
                        VStack(alignment: .leading, spacing: Theme.Spacing.small) { statValues(stats) }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func statValues(_ stats: MarketStats) -> some View {
        LabeledValue(title: String(localized: "24h High"), value: Formatters.usd(stats.highPrice))
        LabeledValue(title: String(localized: "24h Low"), value: Formatters.usd(stats.lowPrice))
        LabeledValue(title: String(localized: "24h Volume"), value: Formatters.btc(stats.volume.floored(toStep: 1)))
    }

    private var priceAccessibilityLabel: String {
        guard let price else { return String(localized: "Bitcoin price unavailable") }
        let spoken = Formatters.spokenUSD(price.value)
        guard let stats else { return String(localized: "Bitcoin price \(spoken)") }
        let change = PriceDirection(stats.priceChangePercent)
        let percent = Formatters.percent(abs(stats.priceChangePercent))
        return String(localized: "Bitcoin price \(spoken), \(change.spokenWord) \(percent)")
    }

    // MARK: Banners

    @ViewBuilder
    private var banners: some View {
        switch connection {
        case .offline:
            StatusBanner(
                systemImage: "wifi.slash",
                text: String(localized: "Offline. Trading is paused until the live price returns.")
            )
                .accessibilityIdentifier("market.offlineBanner")
        case .reconnecting:
            StatusBanner(systemImage: "arrow.triangle.2.circlepath", text: String(localized: "Reconnecting to live prices…"))
        default:
            EmptyView()
        }
        if case .stale(_, let since) = chartState {
            StatusBanner(
                systemImage: "clock.arrow.circlepath",
                text: String(
                    localized: "Showing saved chart. Last updated \(since.formatted(date: .omitted, time: .shortened))."
                ),
                tint: .yellow
            )
        }
    }

    // MARK: Chart

    private var intervalPicker: some View {
        Picker(String(localized: "Interval"), selection: Binding(get: { interval }, set: { onSelectInterval($0) })) {
            ForEach(CandleInterval.allCases, id: \.self) { interval in
                Text(interval.displayName).tag(interval)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("market.interval")
    }

    private var chartCard: some View {
        ZStack(alignment: .topLeading) {
            switch chartState {
            case .loading:
                ChartSkeleton()
            case .loaded(let series), .stale(let series, _):
                CandleChartView(series: series, isFollowingLatest: $isFollowingLatest, selectedCandle: $selectedCandle)
                    .accessibilityElement()
                    .accessibilityLabel(String(localized: "Bitcoin price chart"))
                    .accessibilityValue(CandleChartDescriptor.summary(Array(series.candles.suffix(200))))
                    .accessibilityChartDescriptor(CandleChartDescriptor(series: series))
                    .accessibilityIdentifier("market.chart")
                if let selectedCandle {
                    OHLCTooltip(candle: selectedCandle)
                        .padding(Theme.Spacing.small)
                }
                if !isFollowingLatest {
                    jumpToNow
                }
            case .failed(let message):
                ContentUnavailableView {
                    Label(String(localized: "Chart unavailable"), systemImage: "chart.line.downtrend.xyaxis")
                } description: {
                    Text(message)
                } actions: {
                    Button(String(localized: "Try Again"), action: onRetry).secondaryButtonStyle()
                }
            }
        }
        .frame(height: 320)
        .padding(Theme.Spacing.small)
        .glassContainer()
    }

    private var jumpToNow: some View {
        Button {
            isFollowingLatest = true
        } label: {
            Label(String(localized: "Jump to now"), systemImage: "arrow.right.to.line")
                .font(.caption.weight(.semibold))
                .frame(minHeight: Theme.minimumTapTarget)
        }
        .secondaryButtonStyle()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(Theme.Spacing.small)
        .accessibilityIdentifier("market.jumpToNow")
    }

    private var tradeButton: some View {
        Button(action: onTrade) {
            Text(String(localized: "Trade"))
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: Theme.minimumTapTarget)
        }
        .tradeButtonStyle(tint: Theme.bitcoin)
        .padding(.horizontal, Theme.Spacing.large)
        .padding(.bottom, Theme.Spacing.small)
        .accessibilityIdentifier("market.tradeButton")
    }
}

/// Open, high, low, close and volume of the selected candle.
struct OHLCTooltip: View {
    let candle: Candle

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(candle.openTime.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
            row("O", candle.open)
            row("H", candle.high)
            row("L", candle.low)
            row("C", candle.close)
            Text("V \(Formatters.btc(candle.volume))").font(.caption2).monospacedDigit()
        }
        .padding(Theme.Spacing.small)
        .glassContainer(cornerRadius: 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("market.tooltip")
    }

    private func row(_ label: String, _ price: Price) -> some View {
        Text(verbatim: "\(label) \(Formatters.usd(price))").font(.caption2.weight(.medium)).monospacedDigit()
    }
}

/// A placeholder while candles load.
struct ChartSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.allowsDecorativeMotion) private var allowsDecorativeMotion
    @State private var pulse = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(0..<18, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(.secondary.opacity(0.25))
                    .frame(width: 8, height: CGFloat(40 + (index * 37) % 120))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(pulse ? 0.4 : 1)
        .onAppear {
            guard !reduceMotion, allowsDecorativeMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever()) { pulse = true }
        }
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Loading chart"))
        .accessibilityIdentifier("market.chartLoading")
    }
}

extension CandleInterval {
    var displayName: String {
        switch self {
        case .oneMinute: "1m"
        case .fiveMinutes: "5m"
        case .fifteenMinutes: "15m"
        case .oneHour: "1h"
        case .fourHours: "4h"
        case .oneDay: "1d"
        }
    }
}

#if DEBUG
#Preview("Loaded") {
    NavigationStack {
        MarketContent(
            price: PreviewData.price,
            direction: .up,
            stats: PreviewData.stats,
            connection: .connected,
            interval: .oneMinute,
            chartState: .loaded(PreviewData.series(.oneMinute))
        )
    }
    .background(AppBackground())
}

#Preview("Loading") {
    NavigationStack {
        MarketContent(price: nil, direction: .flat, stats: nil, connection: .connecting, interval: .oneHour, chartState: .loading)
    }
    .background(AppBackground())
}

#Preview("Offline, stale") {
    NavigationStack {
        MarketContent(
            price: PreviewData.price,
            direction: .down,
            stats: PreviewData.stats,
            connection: .offline,
            interval: .fifteenMinutes,
            chartState: .stale(PreviewData.series(.fifteenMinutes), since: .now.addingTimeInterval(-3_600))
        )
    }
    .background(AppBackground())
}

#Preview("Error") {
    NavigationStack {
        MarketContent(
            price: nil,
            direction: .flat,
            stats: nil,
            connection: .reconnecting(attempt: 3),
            interval: .oneDay,
            chartState: .failed(MarketDataError.unreachable.userMessage)
        )
    }
    .background(AppBackground())
}

#Preview("Light, large text") {
    NavigationStack {
        MarketContent(
            price: PreviewData.price,
            direction: .up,
            stats: PreviewData.stats,
            connection: .connected,
            interval: .oneMinute,
            chartState: .loaded(PreviewData.series(.oneMinute))
        )
    }
    .background(AppBackground())
    .preferredColorScheme(.light)
    .dynamicTypeSize(.accessibility2)
}
#endif
