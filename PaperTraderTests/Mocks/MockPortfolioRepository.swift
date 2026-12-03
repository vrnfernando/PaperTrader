import Foundation
@testable import PaperTrader

final class MockPortfolioRepository: PortfolioRepository {
    struct State: Sendable {
        var wallet = Wallet.initial
        /// Oldest first.
        var trades: [Trade] = []
        var snapshot: PortfolioSnapshot?
        var loadError: MockError?
        var executeError: MockError?
        var resetTargets: [Wallet] = []
        var savedSnapshots: [PortfolioSnapshot] = []
        /// Suspends inside `loadWallet` and `execute`, so unserialized callers would interleave.
        var yieldsDuringCalls = false
        var integrity = LedgerIntegrity.valid
        var rebuildCount = 0
        var changeSubscribers: [AsyncStream<Void>.Continuation] = []
    }

    let state = Locked(State())

    func loadWallet() async throws -> Wallet {
        if state.current.yieldsDuringCalls { await Task.yield() }
        let current = state.current
        if let error = current.loadError { throw error }
        return current.wallet
    }

    func execute(_ trade: Trade, resulting wallet: Wallet) async throws {
        if state.current.yieldsDuringCalls { await Task.yield() }
        try state.withLock {
            if let error = $0.executeError { throw error }
            $0.trades.append(trade)
            $0.wallet = wallet
        }
        notifyChange()
    }

    func trades(limit: Int, offset: Int) async throws -> [Trade] {
        let current = state.current
        if let error = current.loadError { throw error }
        return Array(current.trades.reversed().dropFirst(offset).prefix(limit))
    }

    func ledger() async throws -> [Trade] {
        let current = state.current
        if let error = current.loadError { throw error }
        return current.trades
    }

    func reset(to initial: Wallet) async throws {
        state.withLock {
            $0.resetTargets.append(initial)
            $0.trades = []
            $0.wallet = initial
        }
        notifyChange()
    }

    func latestSnapshot() async throws -> PortfolioSnapshot? {
        state.current.snapshot
    }

    func saveSnapshot(_ snapshot: PortfolioSnapshot) async throws {
        state.withLock { $0.savedSnapshots.append(snapshot) }
    }

    func verifyIntegrity() async throws -> LedgerIntegrity {
        state.current.integrity
    }

    func rebuildWalletFromLedger() async throws -> Wallet {
        let wallet = try state.withLock { state in
            state.rebuildCount += 1
            state.wallet = try LedgerReplay.wallet(replaying: state.trades, from: .initial)
            state.integrity = .valid
            return state.wallet
        }
        notifyChange()
        return wallet
    }

    func changes() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        state.withLock { $0.changeSubscribers.append(continuation) }
        return stream
    }

    /// Simulates a change made elsewhere, such as by the trading engine.
    func notifyChange() {
        for subscriber in state.current.changeSubscribers {
            subscriber.yield()
        }
    }
}
