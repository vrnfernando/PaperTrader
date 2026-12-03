import Foundation
import SwiftData

/// Wallet, ledger and snapshot storage on its own model context, off the main thread.
///
/// Every write runs as one transaction: changes are saved together, or rolled back together when
/// any step (including sealing) throws, so memory and disk never hold half a trade. The store
/// takes the signer per call; sealing happens inside the transaction.
@ModelActor
actor PortfolioStore {
    struct WalletState: Sendable {
        let wallet: Wallet
        let seal: Data?
        let ledger: LedgerState
    }

    /// Runs just before each save. Fault injection for tests; `nil` in the app.
    private var beforeSave: (@Sendable () throws -> Void)?

    func setBeforeSave(_ hook: (@Sendable () throws -> Void)?) {
        beforeSave = hook
    }

    // MARK: - Wallet

    func walletState() throws -> WalletState? {
        guard let record = try walletRecord() else { return nil }
        let wallet = try StoredDecimal.wallet(usd: record.usd, btc: record.btc)
        return WalletState(wallet: wallet, seal: record.seal, ledger: try ledgerState(for: wallet))
    }

    /// Inserts the initial wallet unless one exists. Returns whether it seeded.
    func seedIfNeeded(_ initial: Wallet, signer: any LedgerSigning, at date: Date) throws -> Bool {
        guard try walletRecord() == nil else { return false }
        try transaction {
            let seal = try signer.seal(LedgerState(wallet: initial, latestTradeId: nil, tradeCount: 0))
            modelContext.insert(WalletRecord(
                usd: StoredDecimal.text(initial.usd.amount),
                btc: StoredDecimal.text(initial.btc.value),
                seal: seal,
                updatedAt: date
            ))
        }
        return true
    }

    /// Appends the trade and stores the resulting wallet with a new seal, atomically.
    func execute(_ trade: Trade, resulting wallet: Wallet, signer: any LedgerSigning, at date: Date) throws {
        guard let record = try walletRecord() else { throw PersistenceError.walletMissing }
        let orderId = trade.clientOrderId
        let duplicates = FetchDescriptor<TradeRecord>(predicate: #Predicate { $0.clientOrderId == orderId })
        guard try modelContext.fetchCount(duplicates) == 0 else { throw PersistenceError.duplicateOrder }

        let count = try modelContext.fetchCount(FetchDescriptor<TradeRecord>())
        let sequence = (try latestTradeRecord()?.sequence ?? 0) + 1
        try transaction {
            modelContext.insert(TradeRecord(trade, sequence: sequence))
            let state = LedgerState(wallet: wallet, latestTradeId: trade.id, tradeCount: count + 1)
            try store(wallet, in: record, seal: try signer.seal(state), at: date)
        }
    }

    /// Deletes every trade and stores `initial` with a new seal, atomically.
    func reset(to initial: Wallet, signer: any LedgerSigning, at date: Date) throws {
        try transaction {
            for trade in try modelContext.fetch(FetchDescriptor<TradeRecord>()) {
                modelContext.delete(trade)
            }
            let seal = try signer.seal(LedgerState(wallet: initial, latestTradeId: nil, tradeCount: 0))
            if let record = try walletRecord() {
                try store(initial, in: record, seal: seal, at: date)
            } else {
                modelContext.insert(WalletRecord(
                    usd: StoredDecimal.text(initial.usd.amount),
                    btc: StoredDecimal.text(initial.btc.value),
                    seal: seal,
                    updatedAt: date
                ))
            }
        }
    }

    /// Replaces the balances (after a rebuild from the ledger) and reseals them.
    func replaceWallet(with wallet: Wallet, signer: any LedgerSigning, at date: Date) throws {
        guard let record = try walletRecord() else { throw PersistenceError.walletMissing }
        let ledger = try ledgerState(for: wallet)
        try transaction {
            try store(wallet, in: record, seal: try signer.seal(ledger), at: date)
        }
    }

    // MARK: - Ledger

    /// Newest first.
    func trades(limit: Int, offset: Int) throws -> [Trade] {
        var descriptor = FetchDescriptor<TradeRecord>(sortBy: [
            SortDescriptor(\.executedAt, order: .reverse),
            SortDescriptor(\.sequence, order: .reverse)
        ])
        descriptor.fetchLimit = max(0, limit)
        descriptor.fetchOffset = max(0, offset)
        return try modelContext.fetch(descriptor).map { record throws(PersistenceError) in try record.trade() }
    }

    /// Oldest first, in the order the trades were made.
    func ledger() throws -> [Trade] {
        let descriptor = FetchDescriptor<TradeRecord>(sortBy: [SortDescriptor(\.sequence)])
        return try modelContext.fetch(descriptor).map { record throws(PersistenceError) in try record.trade() }
    }

    // MARK: - Snapshot

    func latestSnapshot() throws -> PortfolioSnapshot? {
        guard let record = try modelContext.fetch(FetchDescriptor<PortfolioSnapshotRecord>()).first else { return nil }
        return PortfolioSnapshot(
            wallet: try StoredDecimal.wallet(usd: record.usd, btc: record.btc),
            price: try StoredDecimal.price(record.price, field: "price"),
            takenAt: record.takenAt
        )
    }

    func saveSnapshot(_ snapshot: PortfolioSnapshot) throws {
        try transaction {
            let usd = StoredDecimal.text(snapshot.wallet.usd.amount)
            let btc = StoredDecimal.text(snapshot.wallet.btc.value)
            let price = StoredDecimal.text(snapshot.price.value)
            if let record = try modelContext.fetch(FetchDescriptor<PortfolioSnapshotRecord>()).first {
                record.usd = usd
                record.btc = btc
                record.price = price
                record.takenAt = snapshot.takenAt
            } else {
                modelContext.insert(PortfolioSnapshotRecord(usd: usd, btc: btc, price: price, takenAt: snapshot.takenAt))
            }
        }
    }

    // MARK: - Helpers

    /// Row counts, for tests and diagnostics.
    func counts() throws -> (wallets: Int, trades: Int) {
        let wallets = try modelContext.fetchCount(FetchDescriptor<WalletRecord>())
        return (wallets, try modelContext.fetchCount(FetchDescriptor<TradeRecord>()))
    }

    private func walletRecord() throws -> WalletRecord? {
        try modelContext.fetch(FetchDescriptor<WalletRecord>()).first
    }

    private func latestTradeRecord() throws -> TradeRecord? {
        var descriptor = FetchDescriptor<TradeRecord>(sortBy: [SortDescriptor(\.sequence, order: .reverse)])
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func ledgerState(for wallet: Wallet) throws -> LedgerState {
        LedgerState(
            wallet: wallet,
            latestTradeId: try latestTradeRecord()?.id,
            tradeCount: try modelContext.fetchCount(FetchDescriptor<TradeRecord>())
        )
    }

    private func store(_ wallet: Wallet, in record: WalletRecord, seal: Data, at date: Date) throws {
        record.usd = StoredDecimal.text(wallet.usd.amount)
        record.btc = StoredDecimal.text(wallet.btc.value)
        record.seal = seal
        record.updatedAt = date
    }

    /// Applies `changes` and saves, or rolls everything back if any step throws.
    private func transaction(_ changes: () throws -> Void) throws {
        modelContext.autosaveEnabled = false
        do {
            try changes()
            try beforeSave?()
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }
}
