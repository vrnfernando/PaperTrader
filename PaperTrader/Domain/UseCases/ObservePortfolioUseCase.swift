import Foundation

protocol ObservePortfolioUseCase: Sendable {
    /// Emits the portfolio now, then again on every price tick, connection change and ledger
    /// change. Starts from the last stored snapshot price, marked as an estimate, until a live
    /// tick arrives. Throws if balances cannot be loaded.
    func execute() -> AsyncThrowingStream<Portfolio, any Error>
}

struct DefaultObservePortfolioUseCase: ObservePortfolioUseCase {
    private let repository: any PortfolioRepository
    private let stream: any LiveMarketStream
    private let clock: any Clock
    private let initialCapital: Money

    init(repository: any PortfolioRepository, stream: any LiveMarketStream, clock: any Clock, initialCapital: Money) {
        self.repository = repository
        self.stream = stream
        self.clock = clock
        self.initialCapital = initialCapital
    }

    func execute() -> AsyncThrowingStream<Portfolio, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(emit: @escaping @Sendable (Portfolio) -> Void) async throws {
        // Subscribe before the first load so no change between load and subscription is missed.
        let changes = repository.changes()
        let ticks = stream.priceTicks()
        let connectionStates = stream.connectionStates()

        let state = PortfolioState(initialCapital: initialCapital, valuation: await initialValuation())
        emit(try await state.reload(wallet: repository.loadWallet(), ledger: repository.ledger()))

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { [clock] in
                for await tick in ticks {
                    emit(await state.apply(price: tick.price, at: clock.now))
                }
            }
            group.addTask {
                for await connection in connectionStates {
                    if let portfolio = await state.apply(connection: connection) {
                        emit(portfolio)
                    }
                }
            }
            group.addTask { [repository] in
                for await _ in changes {
                    emit(try await state.reload(wallet: repository.loadWallet(), ledger: repository.ledger()))
                }
            }
            try await group.waitForAll()
        }
    }

    private func initialValuation() async -> Portfolio.Valuation {
        // The snapshot only seeds an estimate; without one the portfolio starts unvalued.
        guard let snapshot = try? await repository.latestSnapshot() else { return .unavailable }
        return .lastKnown(snapshot.price, asOf: snapshot.takenAt)
    }
}

/// Serializes the inputs of `DefaultObservePortfolioUseCase`.
private actor PortfolioState {
    private let initialCapital: Money
    private var wallet = Wallet.initial
    private var costBasis = CostBasis()
    private var valuation: Portfolio.Valuation
    private var lastTickAt: Date?

    init(initialCapital: Money, valuation: Portfolio.Valuation) {
        self.initialCapital = initialCapital
        self.valuation = valuation
    }

    func reload(wallet: Wallet, ledger: [Trade]) -> Portfolio {
        self.wallet = wallet
        costBasis = CostBasis(trades: ledger)
        return portfolio
    }

    func apply(price: Price, at date: Date) -> Portfolio {
        valuation = .live(price)
        lastTickAt = date
        return portfolio
    }

    /// Downgrades a live valuation to last-known when the stream stops being connected.
    func apply(connection: StreamConnectionState) -> Portfolio? {
        guard !connection.isConnected, case .live(let price) = valuation, let lastTickAt else { return nil }
        valuation = .lastKnown(price, asOf: lastTickAt)
        return portfolio
    }

    private var portfolio: Portfolio {
        Portfolio(wallet: wallet, costBasis: costBasis, valuation: valuation, initialCapital: initialCapital)
    }
}
