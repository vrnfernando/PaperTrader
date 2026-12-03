import SwiftUI

struct PortfolioView: View {
    @State var model: PortfolioViewModel

    var body: some View {
        PortfolioContent(state: model.state)
            .task { await model.run() }
    }
}

/// The Portfolio screen for a given state.
struct PortfolioContent: View {
    let state: PortfolioViewModel.State

    var body: some View {
        ScrollView {
            switch state {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, minHeight: 300)
            case .failed(let message):
                ContentUnavailableView(
                    String(localized: "Portfolio unavailable"),
                    systemImage: "exclamationmark.triangle",
                    description: Text(message)
                )
            case .loaded(let portfolio):
                loaded(portfolio)
            }
        }
        .navigationTitle(String(localized: "Portfolio"))
    }

    private func loaded(_ portfolio: Portfolio) -> some View {
        VStack(spacing: Theme.Spacing.large) {
            GlassCard {
                HStack(alignment: .center, spacing: Theme.Spacing.large) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                        Text(String(localized: "Total value")).font(.subheadline).foregroundStyle(.secondary)
                        Text(portfolio.totalValue.map { Formatters.usd($0) } ?? "—")
                            .font(.system(.largeTitle, design: .rounded).weight(.bold))
                            .monospacedDigit()
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                            .accessibilityIdentifier("portfolio.totalValue")
                        if let pnl = portfolio.totalPnL, let percent = portfolio.totalPnLPercent {
                            pnlText(pnl, percent: percent)
                        }
                        if case .lastKnown(_, let asOf) = portfolio.valuation {
                            Text(String(
                                localized: "Estimate at last known price, \(asOf.formatted(date: .omitted, time: .shortened))"
                            ))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("portfolio.estimate")
                        }
                    }
                    Spacer(minLength: 0)
                    AllocationRing(btcShare: portfolio.btcAllocation)
                }
            }
            GlassCard {
                VStack(spacing: Theme.Spacing.medium) {
                    row(String(localized: "USD balance"), Formatters.usd(portfolio.wallet.usd), id: "portfolio.usd")
                    row(String(localized: "BTC balance"), Formatters.btc(portfolio.wallet.btc), id: "portfolio.btc")
                    if let btcValue = portfolio.btcValue {
                        row(String(localized: "BTC value"), Formatters.usd(btcValue), id: "portfolio.btcValue")
                    }
                    Divider()
                    row(
                        String(localized: "Average cost"),
                        portfolio.averageCost.map { Formatters.usd($0) } ?? "—",
                        id: "portfolio.averageCost"
                    )
                    row(
                        String(localized: "Unrealized P&L"),
                        portfolio.unrealizedPnL.map { Formatters.signedUSD($0) } ?? "—",
                        id: "portfolio.unrealized",
                        color: portfolio.unrealizedPnL.map { Theme.color(for: PriceDirection($0.amount)) }
                    )
                    row(
                        String(localized: "Realized P&L"),
                        Formatters.signedUSD(portfolio.realizedPnL),
                        id: "portfolio.realized",
                        color: Theme.color(for: PriceDirection(portfolio.realizedPnL.amount))
                    )
                }
            }
        }
        .padding(Theme.Spacing.large)
    }

    private func pnlText(_ pnl: Money, percent: Decimal) -> some View {
        let direction = PriceDirection(pnl.amount)
        return Text(verbatim: "\(direction.glyph) \(Formatters.signedUSD(pnl)) (\(Formatters.percent(percent)))")
            .font(.headline)
            .monospacedDigit()
            .foregroundStyle(Theme.color(for: direction))
            .accessibilityLabel(String(
                localized: "Profit and loss \(direction.spokenWord) \(Formatters.usd(Money(abs(pnl.amount))))"
            ))
            .accessibilityIdentifier("portfolio.pnl")
    }

    private func row(_ title: String, _ value: String, id: String, color: Color? = nil) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .monospacedDigit()
                .fontWeight(.semibold)
                .foregroundStyle(color ?? .primary)
        }
        .font(.callout)
        // One element per row: VoiceOver reads "USD balance, $10,000.00", and UI tests read the
        // value by identifier.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityIdentifier(id)
    }
}

/// USD vs BTC share of the total value.
struct AllocationRing: View {
    let btcShare: Double?

    var body: some View {
        let share = btcShare ?? 0
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 10)
            Circle()
                .trim(from: 0, to: share)
                .stroke(Theme.bitcoin, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text((share).formatted(.percent.precision(.fractionLength(0))))
                .font(.caption.weight(.bold))
                .monospacedDigit()
        }
        .frame(width: 72, height: 72)
        .accessibilityElement()
        .accessibilityLabel(String(
            localized: "Allocation: \(share.formatted(.percent.precision(.fractionLength(0)))) in bitcoin"
        ))
    }
}

#if DEBUG
#Preview("Live") {
    NavigationStack { PortfolioContent(state: .loaded(PreviewData.portfolio(valuation: .live(PreviewData.price)))) }
        .background(AppBackground())
}

#Preview("Estimate (offline)") {
    NavigationStack {
        let valuation = Portfolio.Valuation.lastKnown(PreviewData.price, asOf: .now.addingTimeInterval(-900))
        PortfolioContent(state: .loaded(PreviewData.portfolio(valuation: valuation)))
    }
    .background(AppBackground())
}

#Preview("Loading") {
    NavigationStack { PortfolioContent(state: .loading) }.background(AppBackground())
}

#Preview("Error") {
    NavigationStack { PortfolioContent(state: .failed("Your balances couldn't be loaded.")) }.background(AppBackground())
}
#endif
