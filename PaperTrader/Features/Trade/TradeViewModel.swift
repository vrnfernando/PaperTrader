import Foundation
import Observation

/// The trade sheet: side, amount entry, live estimate, validation and the confirmation step.
@MainActor
@Observable
final class TradeViewModel {
    enum InputMode: Hashable, CaseIterable {
        case usd
        case btc
    }

    enum Phase: Equatable {
        case editing
        /// The price is locked in `request.quote`; waiting for the user to confirm.
        case confirming(OrderRequest)
        case executing
    }

    var side: OrderSide = .buy { didSet { if side != oldValue { amountText = "" } } }
    var mode: InputMode = .usd { didSet { if mode != oldValue { amountText = "" } } }
    var amountText = ""

    private(set) var phase: Phase = .editing
    private(set) var wallet: Wallet?
    private(set) var rules: SymbolRules?
    private(set) var connection: StreamConnectionState = .idle
    /// The latest tick as last shown; refreshed by `refresh()`.
    private(set) var quoteTick: PriceTick?
    private(set) var uptime: Duration
    /// Set after a failed order; cleared when the user edits.
    private(set) var orderError: String?
    private(set) var lastTrade: Trade?
    /// Incremented on each outcome, to drive haptics.
    private(set) var successCount = 0
    private(set) var failureCount = 0
    var toast: String?

    @ObservationIgnored private let executeOrder: any ExecuteMarketOrderUseCase
    @ObservationIgnored private let portfolio: any PortfolioRepository
    @ObservationIgnored private let marketData: any MarketDataRepository
    @ObservationIgnored private let stream: any LiveMarketStream
    @ObservationIgnored private let clock: any Clock
    @ObservationIgnored private let sleeper: any Sleeper
    @ObservationIgnored private let config: TradingConfig
    @ObservationIgnored private let refreshInterval: Duration?
    @ObservationIgnored private var latestTick: PriceTick?

    init(
        executeOrder: any ExecuteMarketOrderUseCase,
        portfolio: any PortfolioRepository,
        marketData: any MarketDataRepository,
        stream: any LiveMarketStream,
        clock: any Clock,
        config: TradingConfig,
        sleeper: any Sleeper = TaskSleeper(),
        refreshInterval: Duration? = .milliseconds(250)
    ) {
        self.executeOrder = executeOrder
        self.portfolio = portfolio
        self.marketData = marketData
        self.stream = stream
        self.clock = clock
        self.config = config
        self.sleeper = sleeper
        self.refreshInterval = refreshInterval
        uptime = clock.uptime
    }

    // MARK: - Derived state

    var amount: Decimal? { AmountParser.parse(amountText) }

    var input: OrderInput? {
        guard let amount, amount > 0 else { return nil }
        switch mode {
        case .usd: return .usd(Money(amount))
        case .btc: return BTCAmount(amount).map { .btc($0) }
        }
    }

    /// Age of the shown quote.
    var quoteAge: Duration? {
        quoteTick.map { $0.quote.age(atUptime: uptime) }
    }

    /// Trading needs a connected stream and a quote younger than `maxQuoteAge`.
    var isPriceUsable: Bool {
        guard connection.isConnected, let age = quoteAge else { return false }
        return age >= .zero && age <= config.maxQuoteAge
    }

    /// Why trading is paused, if it is.
    var tradingPausedReason: String? {
        if !connection.isConnected { return TradingError.streamDisconnected.userMessage }
        if quoteTick == nil { return String(localized: "Waiting for a live price…") }
        if !isPriceUsable, let age = quoteAge { return TradingError.stalePrice(age: age).userMessage }
        return nil
    }

    /// The order as it would execute now, or why it wouldn't.
    var preview: Result<ExecutionPlan, TradingError>? {
        guard let input, let wallet, let rules, let tick = quoteTick else { return nil }
        let request = OrderRequest(clientOrderId: UUID(), side: side, input: input, quote: tick.quote)
        let context = MarketContext(isStreamConnected: connection.isConnected, uptime: uptime, now: clock.now)
        do throws(TradingError) {
            return .success(try OrderPlanner(rules: rules, config: config).plan(request, wallet: wallet, context: context))
        } catch {
            return .failure(error)
        }
    }

    /// "≈ 0.00412 BTC at $60,512.34" or "≈ $250.00 at $60,512.34".
    var estimate: String? {
        guard case .success(let plan) = preview else { return nil }
        let trade = plan.trade
        let at = Formatters.usd(trade.price)
        switch mode {
        case .usd: return String(localized: "≈ \(Formatters.btc(trade.btcQuantity)) at \(at)")
        case .btc: return String(localized: "≈ \(Formatters.usd(trade.usdNotional)) at \(at)")
        }
    }

    /// An inline message for the current input. Market-state problems show in the banner instead.
    var validationMessage: String? {
        if let orderError { return orderError }
        if !amountText.isEmpty, input == nil { return TradingError.invalidAmount.userMessage }
        guard case .failure(let error) = preview else { return nil }
        switch error {
        case .stalePrice, .streamDisconnected: return nil
        default: return error.userMessage
        }
    }

    /// The locked order as it would execute at the locked price, for the confirmation step.
    var lockedPlan: ExecutionPlan? {
        guard case .confirming(let request) = phase, let wallet, let rules else { return nil }
        let context = MarketContext(isStreamConnected: true, uptime: request.quote.receivedAt, now: clock.now)
        return try? OrderPlanner(rules: rules, config: config).plan(request, wallet: wallet, context: context)
    }

    /// How long ago the locked price was received.
    var lockedQuoteAge: Duration? {
        guard case .confirming(let request) = phase else { return nil }
        return request.quote.age(atUptime: uptime)
    }

    var canReview: Bool {
        guard phase == .editing, isPriceUsable, case .success = preview else { return false }
        return true
    }

    // MARK: - Actions

    /// Fills the amount with a share of the available balance.
    func applyFraction(_ fraction: OrderFraction) {
        guard let wallet, let rules else { return }
        switch OrderSizing.input(for: fraction, side: side, wallet: wallet, rules: rules) {
        case .usd(let money):
            mode = .usd
            amountText = plainText(money.amount.rounded(scale: 2, mode: .down))
        case .btc(let amount):
            mode = .btc
            amountText = plainText(amount.value)
        }
        orderError = nil
    }

    func editAmount(_ text: String) {
        amountText = text
        orderError = nil
    }

    /// Locks the current quote and moves to confirmation.
    func review() {
        refresh()
        guard canReview, let input, let tick = quoteTick else { return }
        phase = .confirming(OrderRequest(clientOrderId: UUID(), side: side, input: input, quote: tick.quote))
    }

    func cancelConfirmation() {
        if case .confirming = phase { phase = .editing }
    }

    /// Executes the locked order. The engine re-checks freshness at execution time.
    func confirm() async {
        guard case .confirming(let request) = phase else { return }
        phase = .executing
        do throws(TradingError) {
            let trade = try await executeOrder.execute(request)
            lastTrade = trade
            amountText = ""
            orderError = nil
            successCount += 1
            let verb = trade.side == .buy ? String(localized: "Bought") : String(localized: "Sold")
            toast = String(localized: "\(verb) \(Formatters.btc(trade.btcQuantity)) at \(Formatters.usd(trade.price))")
        } catch {
            orderError = error.userMessage
            failureCount += 1
        }
        phase = .editing
        await reloadWallet()
    }

    // MARK: - Feed

    /// Loads the wallet and rules, then follows ticks, connection and ledger changes until cancelled.
    func run() async {
        let ticks = stream.priceTicks()
        let states = stream.connectionStates()
        let changes = portfolio.changes()
        await reloadWallet()
        if rules == nil { rules = try? await marketData.symbolRules() }

        await withTaskGroup(of: Void.self) { group in
            group.addTask { for await tick in ticks { await self.receive(tick) } }
            group.addTask { for await state in states { await self.apply(connection: state) } }
            group.addTask { for await _ in changes { await self.reloadWallet() } }
            if let refreshInterval {
                group.addTask {
                    while !Task.isCancelled {
                        guard (try? await self.sleeper.sleep(for: refreshInterval)) != nil else { return }
                        await self.refresh()
                    }
                }
            }
        }
    }

    func receive(_ tick: PriceTick) {
        latestTick = tick
        if quoteTick == nil { refresh() }
    }

    func apply(connection state: StreamConnectionState) {
        connection = state
    }

    /// Shows the newest tick and advances the quote age. Runs a few times a second.
    func refresh() {
        quoteTick = latestTick
        uptime = clock.uptime
    }

    func reloadWallet() async {
        if let loaded = try? await portfolio.loadWallet() { wallet = loaded }
    }

    func setRules(_ rules: SymbolRules) {
        self.rules = rules
    }

    private func plainText(_ value: Decimal) -> String {
        value.formatted(.number.locale(.autoupdatingCurrent).grouping(.never).precision(.fractionLength(0...8)))
    }
}
