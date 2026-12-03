#if DEBUG
import Foundation

/// Deterministic sample values for SwiftUI previews. Built from the synthetic market, so previews
/// never touch the network or the device's store.
enum PreviewData {
    static let market: SyntheticMarket = {
        guard let market = SyntheticMarket(seed: 42) else { preconditionFailure("The default anchor is a positive price") }
        return market
    }()

    static var price: Price { market.currentPrice }
    static var stats: MarketStats { market.stats(at: .now) }

    static func series(_ interval: CandleInterval) -> CandleSeries {
        CandleSeries(market.history(interval: interval, limit: 150, now: .now))
    }

    static var trades: [Trade] {
        let wallet = Wallet.initial
        let first = trade(.buy, quantity: "0.05", price: "59850.12", minutesAgo: 30, from: wallet)
        let second = trade(.buy, quantity: "0.02", price: "60110.40", minutesAgo: 1_500, from: first.1)
        let third = trade(.sell, quantity: "0.03", price: "60420.00", minutesAgo: 3_000, from: second.1)
        return [first.0, second.0, third.0]
    }

    static var historySections: [HistoryViewModel.DaySection] {
        let calendar = Calendar.current
        return Dictionary(grouping: trades) { calendar.startOfDay(for: $0.executedAt) }
            .map { HistoryViewModel.DaySection(day: $0.key, trades: $0.value) }
            .sorted { $0.day > $1.day }
    }

    static func portfolio(valuation: Portfolio.Valuation) -> Portfolio {
        let ledger = trades.reversed()
        let wallet = (try? LedgerReplay.wallet(replaying: Array(ledger), from: .initial)) ?? .initial
        return Portfolio(
            wallet: wallet,
            costBasis: CostBasis(trades: Array(ledger)),
            valuation: valuation,
            initialCapital: Money(10_000)
        )
    }

    static var plan: ExecutionPlan? {
        guard let rules = BundledSymbolRules.load(), let amount = BTCAmount(Decimal(string: "0.00412") ?? 0) else { return nil }
        let request = OrderRequest(
            clientOrderId: UUID(),
            side: .buy,
            input: .btc(amount),
            quote: PriceQuote(price: price, tradeId: 1, receivedAt: .zero)
        )
        let context = MarketContext(isStreamConnected: true, uptime: .seconds(1), now: .now)
        return try? OrderPlanner(rules: rules, config: .standard).plan(request, wallet: .initial, context: context)
    }

    /// A trade model on an in-memory store and the synthetic stream.
    @MainActor
    static func tradeModel() -> TradeViewModel {
        let clock = SystemClock()
        let repository = PreviewPortfolioRepository()
        let marketData = PreviewMarketData()
        let stream = ReplayMarketStream(market: market, clock: clock)
        let engine = TradingEngine(repository: repository, marketData: marketData, clock: clock)
        Task {
            await engine.observeStream(stream)
            await stream.start()
        }
        return TradeViewModel(
            executeOrder: DefaultExecuteMarketOrderUseCase(executor: engine),
            portfolio: repository,
            marketData: marketData,
            stream: stream,
            clock: clock,
            config: .standard
        )
    }

    private static func trade(
        _ side: OrderSide,
        quantity: String,
        price text: String,
        minutesAgo: Int,
        from wallet: Wallet
    ) -> (Trade, Wallet) {
        let quantity = BTCAmount(Decimal(string: quantity) ?? 0) ?? .zero
        let price = Price(Decimal(string: text) ?? 0) ?? market.currentPrice
        let notional = price * quantity
        let draft = Trade(
            id: UUID(),
            clientOrderId: UUID(),
            side: side,
            price: price,
            btcQuantity: quantity,
            usdNotional: notional,
            fee: .zero,
            executedAt: .now.addingTimeInterval(TimeInterval(-minutesAgo * 60)),
            priceSourceTradeId: 1_000 + Int64(minutesAgo),
            usdBalanceAfter: .zero,
            btcBalanceAfter: .zero
        )
        let after = (try? LedgerReplay.wallet(replaying: [draft], from: wallet)) ?? wallet
        let trade = Trade(
            id: draft.id,
            clientOrderId: draft.clientOrderId,
            side: side,
            price: price,
            btcQuantity: quantity,
            usdNotional: notional,
            fee: .zero,
            executedAt: draft.executedAt,
            priceSourceTradeId: draft.priceSourceTradeId,
            usdBalanceAfter: after.usd,
            btcBalanceAfter: after.btc
        )
        return (trade, after)
    }
}

/// An in-memory portfolio for previews.
actor PreviewPortfolioRepository: PortfolioRepository {
    private var wallet = Wallet.initial
    private var ledgerEntries: [Trade] = []
    nonisolated private let changeBroadcaster = Broadcaster<Void>(bufferSize: 1, replaysLatest: false)

    func loadWallet() -> Wallet { wallet }

    func execute(_ trade: Trade, resulting wallet: Wallet) {
        ledgerEntries.append(trade)
        self.wallet = wallet
        changeBroadcaster.yield(())
    }

    func trades(limit: Int, offset: Int) -> [Trade] { Array(ledgerEntries.reversed().dropFirst(offset).prefix(limit)) }
    func ledger() -> [Trade] { ledgerEntries }

    func reset(to initial: Wallet) {
        wallet = initial
        ledgerEntries = []
        changeBroadcaster.yield(())
    }

    func latestSnapshot() -> PortfolioSnapshot? { nil }
    func saveSnapshot(_: PortfolioSnapshot) {}
    func verifyIntegrity() -> LedgerIntegrity { .valid }
    func rebuildWalletFromLedger() -> Wallet { wallet }
    nonisolated func changes() -> AsyncStream<Void> { changeBroadcaster.subscribe() }
}

/// Bundled rules and synthetic prices for previews.
struct PreviewMarketData: MarketDataRepository {
    func historicalCandles(interval: CandleInterval, limit: Int) async throws -> [Candle] {
        PreviewData.market.history(interval: interval, limit: limit, now: .now)
    }

    func candles(interval: CandleInterval, since start: Date, limit: Int) async throws -> [Candle] {
        PreviewData.market.history(interval: interval, limit: limit, now: .now).filter { $0.openTime >= start }
    }

    func cachedCandles(interval _: CandleInterval) async -> CachedCandles? { nil }
    func stats24h() async throws -> MarketStats { PreviewData.stats }
    func latestPrice() async throws -> Price { PreviewData.price }

    func symbolRules() async throws -> SymbolRules {
        guard let rules = BundledSymbolRules.load() else { throw TradingError.rulesUnavailable }
        return rules
    }
}

#endif
