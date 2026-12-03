import SwiftUI

struct HistoryView: View {
    @State var model: HistoryViewModel

    var body: some View {
        HistoryContent(state: model.state, hasMore: model.hasMore, onLoadMore: { await model.loadMore() })
            .task { await model.run() }
    }
}

/// The History screen for a given state.
struct HistoryContent: View {
    let state: HistoryViewModel.State
    var hasMore = false
    var onLoadMore: () async -> Void = {}

    var body: some View {
        Group {
            switch state {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .empty:
                ContentUnavailableView(
                    String(localized: "No trades yet"),
                    systemImage: "list.bullet.rectangle",
                    description: Text(String(localized: "Your buys and sells will appear here."))
                )
                .accessibilityIdentifier("history.empty")
            case .failed(let message):
                ContentUnavailableView(
                    String(localized: "History unavailable"),
                    systemImage: "exclamationmark.triangle",
                    description: Text(message)
                )
            case .loaded(let sections):
                list(sections)
            }
        }
        .navigationTitle(String(localized: "History"))
    }

    private func list(_ sections: [HistoryViewModel.DaySection]) -> some View {
        List {
            ForEach(sections) { section in
                Section(section.day.formatted(date: .complete, time: .omitted)) {
                    ForEach(section.trades) { trade in
                        NavigationLink {
                            TradeDetailView(trade: trade)
                        } label: {
                            TradeRow(trade: trade)
                        }
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("history.row")
                        .task {
                            if hasMore, trade.id == sections.last?.trades.last?.id { await onLoadMore() }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("history.list")
    }
}

/// A capsule reading BUY or SELL, so the side never depends on color alone.
struct SideBadge: View {
    let side: OrderSide

    var body: some View {
        Text(side == .buy ? String(localized: "Buy") : String(localized: "Sell"))
            .textCase(.uppercase)
            .font(.caption2.weight(.heavy))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(.white)
            .background(side == .buy ? Theme.up : Theme.down, in: Capsule())
    }
}

struct TradeRow: View {
    let trade: Trade

    var body: some View {
        HStack(spacing: Theme.Spacing.medium) {
            SideBadge(side: trade.side)
            VStack(alignment: .leading, spacing: 2) {
                Text(Formatters.btc(trade.btcQuantity)).font(.callout.weight(.semibold)).monospacedDigit()
                Text(String(localized: "at \(Formatters.usd(trade.price))"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(Formatters.usd(trade.usdNotional)).font(.callout).monospacedDigit()
                Text(trade.executedAt.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Theme.Spacing.xSmall)
        .accessibilityElement(children: .combine)
    }
}

struct TradeDetailView: View {
    let trade: Trade

    var body: some View {
        List {
            Section {
                HStack {
                    SideBadge(side: trade.side)
                    Spacer()
                    Text(trade.executedAt.formatted(date: .abbreviated, time: .standard))
                        .foregroundStyle(.secondary)
                }
            }
            Section(String(localized: "Order")) {
                row(String(localized: "Quantity"), Formatters.btc(trade.btcQuantity))
                row(String(localized: "Price"), Formatters.usd(trade.price))
                row(String(localized: "Value"), Formatters.usd(trade.usdNotional))
                row(String(localized: "Fee"), Formatters.usd(trade.fee))
            }
            Section(String(localized: "Balances after")) {
                row(String(localized: "USD"), Formatters.usd(trade.usdBalanceAfter))
                row(String(localized: "BTC"), Formatters.btc(trade.btcBalanceAfter))
            }
            Section(String(localized: "Reference")) {
                row(String(localized: "Order ID"), trade.clientOrderId.uuidString)
                row(String(localized: "Price source trade"), "#\(trade.priceSourceTradeId)")
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(String(localized: "Trade"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("history.detail")
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) {
            Text(value).monospacedDigit().textSelection(.enabled)
        }
    }
}

#if DEBUG
#Preview("Loaded") {
    NavigationStack { HistoryContent(state: .loaded(PreviewData.historySections)) }.background(AppBackground())
}

#Preview("Empty") {
    NavigationStack { HistoryContent(state: .empty) }.background(AppBackground())
}

#Preview("Detail") {
    NavigationStack { TradeDetailView(trade: PreviewData.trades[0]) }.background(AppBackground())
}
#endif
