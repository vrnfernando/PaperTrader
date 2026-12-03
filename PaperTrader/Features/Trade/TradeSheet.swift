import SwiftUI

/// The trade panel: Buy/Sell, amount entry, live estimate, validation and confirmation.
struct TradeSheet: View {
    @Bindable var model: TradeViewModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isAmountFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.large) {
                    if let reason = model.tradingPausedReason {
                        StatusBanner(systemImage: "pause.circle", text: reason)
                            .accessibilityIdentifier("trade.pausedBanner")
                    }
                    sidePicker
                    balances
                    amountEntry
                    chips
                    feedback
                    reviewButton
                }
                .padding(Theme.Spacing.large)
            }
            .navigationTitle(String(localized: "Trade BTC"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Close")) { dismiss() }
                        .accessibilityIdentifier("trade.close")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(String(localized: "Done")) { isAmountFocused = false }
                }
            }
            .overlay { confirmationOverlay }
            .toast($model.toast)
        }
        .task { await model.run() }
        .sensoryFeedback(.success, trigger: model.successCount)
        .sensoryFeedback(.error, trigger: model.failureCount)
        .sensoryFeedback(.selection, trigger: model.side)
    }

    // MARK: Sections

    private var sidePicker: some View {
        Picker(String(localized: "Side"), selection: $model.side) {
            Text(String(localized: "Buy")).tag(OrderSide.buy)
            Text(String(localized: "Sell")).tag(OrderSide.sell)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("trade.side")
    }

    private var balances: some View {
        // Side by side when it fits; stacked at large accessibility text sizes.
        ViewThatFits(in: .horizontal) {
            HStack {
                availableUSD
                Spacer()
                availableBTC
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
                availableUSD
                availableBTC
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Theme.Spacing.medium)
        .glassContainer(cornerRadius: 16)
    }

    private var availableUSD: some View {
        LabeledValue(title: String(localized: "USD available"), value: model.wallet.map { Formatters.usd($0.usd) } ?? "—")
            .accessibilityIdentifier("trade.availableUSD")
    }

    private var availableBTC: some View {
        LabeledValue(title: String(localized: "BTC available"), value: model.wallet.map { Formatters.btc($0.btc) } ?? "—")
            .accessibilityIdentifier("trade.availableBTC")
    }

    private var amountEntry: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            HStack {
                Text(verbatim: model.mode == .usd ? "$" : "₿")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField(
                    model.mode == .usd ? String(localized: "Amount in USD") : String(localized: "Amount in BTC"),
                    text: Binding(get: { model.amountText }, set: { model.editAmount($0) })
                )
                .keyboardType(.decimalPad)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .focused($isAmountFocused)
                .accessibilityIdentifier("trade.amount")
                Picker(String(localized: "Unit"), selection: $model.mode) {
                    Text("USD").tag(TradeViewModel.InputMode.usd)
                    Text("BTC").tag(TradeViewModel.InputMode.btc)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .accessibilityIdentifier("trade.unit")
            }
            .padding(Theme.Spacing.medium)
            .glassContainer(cornerRadius: 16)
        }
    }

    private var chips: some View {
        GlassGroup {
            // One row when it fits; two rows of two at large accessibility text sizes.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.small) { chipButtons(OrderFraction.allCases) }
                VStack(spacing: Theme.Spacing.small) {
                    HStack(spacing: Theme.Spacing.small) { chipButtons([.quarter, .half]) }
                    HStack(spacing: Theme.Spacing.small) { chipButtons([.threeQuarters, .max]) }
                }
            }
        }
    }

    private func chipButtons(_ fractions: [OrderFraction]) -> some View {
        ForEach(fractions, id: \.self) { fraction in
            Button(fraction.title) { model.applyFraction(fraction) }
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: Theme.minimumTapTarget)
                .secondaryButtonStyle()
                .accessibilityIdentifier("trade.chip.\(fraction.identifier)")
        }
    }

    @ViewBuilder
    private var feedback: some View {
        if let estimate = model.estimate {
            Text(estimate)
                .font(.callout)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("trade.estimate")
        }
        if let message = model.validationMessage {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(Theme.down)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("trade.validation")
        }
    }

    private var reviewButton: some View {
        Button {
            isAmountFocused = false
            model.review()
        } label: {
            Text(model.side == .buy ? String(localized: "Review Buy") : String(localized: "Review Sell"))
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: Theme.minimumTapTarget)
        }
        .tradeButtonStyle(tint: model.side == .buy ? Theme.up : Theme.down)
        .disabled(!model.canReview)
        .accessibilityIdentifier("trade.review")
    }

    // MARK: Confirmation

    @ViewBuilder
    private var confirmationOverlay: some View {
        switch model.phase {
        case .editing:
            EmptyView()
        case .confirming:
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { model.cancelConfirmation() }
                ConfirmationCard(
                    plan: model.lockedPlan,
                    quoteAge: model.lockedQuoteAge,
                    onConfirm: { Task { await model.confirm() } },
                    onCancel: { model.cancelConfirmation() }
                )
                .padding(Theme.Spacing.large)
            }
            .transition(.opacity)
        case .executing:
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea()
                ProgressView(String(localized: "Placing order…"))
                    .padding(Theme.Spacing.xLarge)
                    .glassContainer()
            }
        }
    }
}

/// Shows the locked price, its age and the exact effect, before the user commits.
struct ConfirmationCard: View {
    let plan: ExecutionPlan?
    let quoteAge: Duration?
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            Text(title).font(.title3.weight(.bold))
            if let trade = plan?.trade {
                row(String(localized: "Amount"), Formatters.btc(trade.btcQuantity))
                row(String(localized: "Locked price"), Formatters.usd(trade.price))
                row(String(localized: "Total"), Formatters.usd(trade.usdNotional))
                if trade.fee > .zero {
                    row(String(localized: "Fee"), Formatters.usd(trade.fee))
                }
                if let wallet = plan?.resultingWallet {
                    row(String(localized: "USD after"), Formatters.usd(wallet.usd))
                    row(String(localized: "BTC after"), Formatters.btc(wallet.btc))
                }
            }
            if let quoteAge {
                Text(String(localized: "Price locked \(quoteAge.components.seconds) s ago"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityIdentifier("trade.quoteAge")
            }
            HStack(spacing: Theme.Spacing.medium) {
                Button(String(localized: "Cancel"), action: onCancel)
                    .frame(maxWidth: .infinity, minHeight: Theme.minimumTapTarget)
                    .secondaryButtonStyle()
                    .accessibilityIdentifier("trade.cancel")
                Button(action: onConfirm) {
                    Text(String(localized: "Confirm"))
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: Theme.minimumTapTarget)
                }
                .tradeButtonStyle(tint: plan?.trade.side == .sell ? Theme.down : Theme.up)
                .disabled(plan == nil)
                .accessibilityIdentifier("trade.confirm")
            }
        }
        .padding(Theme.Spacing.xLarge)
        .glassContainer()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trade.confirmation")
    }

    private var title: String {
        plan?.trade.side == .sell ? String(localized: "Confirm Sell") : String(localized: "Confirm Buy")
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().fontWeight(.semibold)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

extension OrderFraction {
    var title: String {
        switch self {
        case .quarter: "25%"
        case .half: "50%"
        case .threeQuarters: "75%"
        case .max: String(localized: "Max")
        }
    }

    var identifier: String {
        switch self {
        case .quarter: "25"
        case .half: "50"
        case .threeQuarters: "75"
        case .max: "max"
        }
    }
}

#if DEBUG
#Preview("Confirmation") {
    ConfirmationCard(plan: PreviewData.plan, quoteAge: .seconds(2), onConfirm: {}, onCancel: {})
        .padding()
        .background(AppBackground())
}

#Preview("Trade sheet (mock market)") {
    TradeSheet(model: PreviewData.tradeModel())
        .background(AppBackground())
}

#Preview("Trade sheet (AX5 text, light)") {
    TradeSheet(model: PreviewData.tradeModel())
        .background(AppBackground())
        .environment(\.dynamicTypeSize, .accessibility5)
        .preferredColorScheme(.light)
}
#endif
