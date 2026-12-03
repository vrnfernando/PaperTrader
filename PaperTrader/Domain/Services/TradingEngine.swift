import Foundation

/// The only code that changes balances (ADR-012).
///
/// Orders, resets and rebuilds run one at a time, in arrival order: each operation finishes,
/// including its save, before the next starts, so no two orders can plan against the same
/// balances. Every order reloads the wallet from the repository, validates it with
/// `OrderPlanner` at exactly the captured quote, and saves the trade and the new wallet in one
/// transaction. A `clientOrderId` executes at most once.
actor TradingEngine: TradeExecuting, AccountResetting {
    private let repository: any PortfolioRepository
    private let marketData: any MarketDataRepository
    private let clock: any Clock
    private let config: TradingConfig

    private var rules: SymbolRules?
    private var isStreamConnected = false
    private var executedOrderIds: Set<UUID> = []
    /// The last queued operation; the next one waits for it.
    private var tail: Task<Void, Never>?
    private var streamObserver: Task<Void, Never>?

    init(
        repository: any PortfolioRepository,
        marketData: any MarketDataRepository,
        clock: any Clock,
        config: TradingConfig = .standard
    ) {
        self.repository = repository
        self.marketData = marketData
        self.clock = clock
        self.config = config
    }

    // MARK: - TradeExecuting

    func execute(_ request: OrderRequest) async throws(TradingError) -> Trade {
        let result = await enqueue { await self.perform(request) }
        return try result.get()
    }

    // MARK: - AccountResetting

    func resetAccount() async throws {
        try await enqueue { () async -> Result<Void, any Error> in
            do {
                try await self.repository.reset(to: self.config.initialWallet)
                return .success(())
            } catch {
                return .failure(error)
            }
        }.get()
    }

    /// Recomputes balances from the ledger after a failed integrity check.
    func rebuildWalletFromLedger() async throws -> Wallet {
        try await enqueue { () async -> Result<Wallet, any Error> in
            do {
                return .success(try await self.repository.rebuildWalletFromLedger())
            } catch {
                return .failure(error)
            }
        }.get()
    }

    // MARK: - Market state

    var streamIsConnected: Bool { isStreamConnected }

    func setStreamConnected(_ connected: Bool) {
        isStreamConnected = connected
    }

    /// Follows the stream's connection state until `stopObservingStream()`.
    func observeStream(_ stream: any LiveMarketStream) {
        streamObserver?.cancel()
        let states = stream.connectionStates()
        streamObserver = Task { [weak self] in
            for await state in states {
                await self?.setStreamConnected(state.isConnected)
            }
        }
    }

    func stopObservingStream() {
        streamObserver?.cancel()
        streamObserver = nil
    }

    /// Replaces the cached exchange rules, e.g. after a refresh.
    func updateRules(_ rules: SymbolRules) {
        self.rules = rules
    }

    // MARK: - Execution

    private func perform(_ request: OrderRequest) async -> Result<Trade, TradingError> {
        guard !executedOrderIds.contains(request.clientOrderId) else { return .failure(.duplicateOrder) }
        do throws(TradingError) {
            let rules = try await currentRules()
            let wallet: Wallet
            do {
                wallet = try await repository.loadWallet()
            } catch {
                return .failure(.persistenceFailed)
            }

            let context = MarketContext(isStreamConnected: isStreamConnected, uptime: clock.uptime, now: clock.now)
            let plan = try OrderPlanner(rules: rules, config: config).plan(request, wallet: wallet, context: context)

            do {
                try await repository.execute(plan.trade, resulting: plan.resultingWallet)
            } catch PersistenceError.duplicateOrder {
                executedOrderIds.insert(request.clientOrderId)
                return .failure(.duplicateOrder)
            } catch {
                return .failure(.persistenceFailed)
            }
            executedOrderIds.insert(request.clientOrderId)
            return .success(plan.trade)
        } catch {
            return .failure(error)
        }
    }

    private func currentRules() async throws(TradingError) -> SymbolRules {
        if let rules { return rules }
        do {
            let loaded = try await marketData.symbolRules()
            rules = loaded
            return loaded
        } catch {
            throw .rulesUnavailable
        }
    }

    /// Runs `operation` after every previously queued operation has finished.
    ///
    /// The operation runs in its own task, so it completes even if the caller is cancelled: a
    /// confirmed order is either fully executed or not at all.
    private func enqueue<Value: Sendable>(_ operation: @escaping @Sendable () async -> Value) async -> Value {
        let previous = tail
        let task = Task {
            await previous?.value
            return await operation()
        }
        tail = Task { _ = await task.value }
        return await task.value
    }
}
