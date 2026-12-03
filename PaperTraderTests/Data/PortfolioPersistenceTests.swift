import SwiftData
import XCTest
@testable import PaperTrader

/// `SwiftDataPortfolioRepository` on an in-memory `ModelContainer`.
final class PortfolioPersistenceTests: XCTestCase {
    // Created per test in setUp; the usual XCTest pattern.
    // swiftlint:disable:next implicitly_unwrapped_optional
    private var container: ModelContainer!
    private let keychain = MockKeychainStore()
    private let clock = FixedClock()
    private lazy var store = PortfolioStore(modelContainer: container)
    private lazy var repository = makeRepository(store: store)

    override func setUpWithError() throws {
        container = try PersistenceStack.makeContainer(inMemory: true)
    }

    private func makeRepository(store: PortfolioStore) -> SwiftDataPortfolioRepository {
        SwiftDataPortfolioRepository(store: store, signer: HMACLedgerSigner(keychain: keychain), clock: clock)
    }

    /// A trade whose balances follow from `wallet`, as the engine would produce.
    private func plan(
        _ side: OrderSide,
        _ quantity: String,
        at price: String,
        fee: String = "0",
        second: Int,
        from wallet: Wallet
    ) throws -> (Trade, Wallet) {
        let draft = try TestData.trade(side, quantity: quantity, at: price, fee: fee, secondsAfterReference: second)
        let resulting = try LedgerReplay.wallet(replaying: [draft], from: wallet)
        let trade = Trade(
            id: draft.id,
            clientOrderId: draft.clientOrderId,
            side: side,
            price: draft.price,
            btcQuantity: draft.btcQuantity,
            usdNotional: draft.usdNotional,
            fee: draft.fee,
            executedAt: draft.executedAt,
            priceSourceTradeId: draft.priceSourceTradeId,
            usdBalanceAfter: resulting.usd,
            btcBalanceAfter: resulting.btc
        )
        return (trade, resulting)
    }

    @discardableResult
    private func executeTrades(_ count: Int) async throws -> (trades: [Trade], wallet: Wallet) {
        var wallet = try await repository.loadWallet()
        var trades: [Trade] = []
        for index in 0..<count {
            let (trade, next) = try plan(
                index.isMultiple(of: 2) ? .buy : .sell,
                "0.001",
                at: "50000",
                second: index,
                from: wallet
            )
            try await repository.execute(trade, resulting: next)
            trades.append(trade)
            wallet = next
        }
        return (trades, wallet)
    }

    // MARK: - Seeding

    func testSeedingHappensExactlyOnce() async throws {
        let first = try await repository.seedIfNeeded()
        let second = try await repository.seedIfNeeded()
        XCTAssertTrue(first)
        XCTAssertFalse(second)

        let wallet = try await repository.loadWallet()
        XCTAssertEqual(wallet, .initial)
        let counts = try await store.counts()
        XCTAssertEqual(counts.wallets, 1)
    }

    func testConcurrentFirstLoadsSeedOneWallet() async throws {
        let repository = repository
        let wallets = try await withThrowingTaskGroup(of: Wallet.self) { group in
            for _ in 0..<20 { group.addTask { try await repository.loadWallet() } }
            return try await group.reduce(into: [Wallet]()) { $0.append($1) }
        }
        XCTAssertEqual(Set(wallets), [.initial])
        let counts = try await store.counts()
        XCTAssertEqual(counts.wallets, 1)
    }

    func testSeedingAgainDoesNotOverwriteAWalletInUse() async throws {
        let (_, wallet) = try await executeTrades(1)
        let seededAgain = try await repository.seedIfNeeded()
        let reloaded = try await makeRepository(store: PortfolioStore(modelContainer: container)).loadWallet()

        XCTAssertFalse(seededAgain)
        XCTAssertEqual(reloaded, wallet)
        XCTAssertNotEqual(reloaded, .initial)
    }

    // MARK: - Precision

    func testDecimalsRoundTripWithoutLoss() async throws {
        _ = try await repository.loadWallet()
        let price = try price("98765.432109876543210987654321")
        let quantity = try btc("0.12345678")
        let trade = Trade(
            id: UUID(),
            clientOrderId: UUID(),
            side: .buy,
            price: price,
            btcQuantity: quantity,
            usdNotional: price * quantity,
            fee: try usd("0.000000000000000000000000000001"),
            executedAt: TestData.referenceDate,
            priceSourceTradeId: .max,
            usdBalanceAfter: try usd("0.3"),
            btcBalanceAfter: try btc("20999999.99999999")
        )
        let resulting = try XCTUnwrap(Wallet(usd: try usd("0.1") + usd("0.2"), btc: try btc("20999999.99999999")))
        try await repository.execute(trade, resulting: resulting)

        let fresh = makeRepository(store: PortfolioStore(modelContainer: container))
        let stored = try await fresh.ledger()
        let reloadedWallet = try await fresh.loadWallet()
        XCTAssertEqual(stored, [trade])
        XCTAssertEqual(stored.first?.usdNotional.amount, price.value * quantity.value)
        XCTAssertEqual(reloadedWallet, resulting)
        XCTAssertEqual(reloadedWallet.usd.amount, try dec("0.3"))
    }

    func testStoredDecimalTextIsPlainAndExact() throws {
        let values = ["0", "-12.5", "0.00000000000000000001", "123456789012345678901234567890.12345678", "1e-30", "5e20"]
        for text in values {
            let value = try XCTUnwrap(Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")))
            let stored = StoredDecimal.text(value)
            XCTAssertFalse(stored.contains("e") || stored.contains("E") || stored.contains(","), stored)
            XCTAssertEqual(try StoredDecimal.decimal(stored, field: "x"), value, text)
        }
    }

    func testCorruptAmountIsReportedNotGuessed() throws {
        XCTAssertThrowsError(try StoredDecimal.money("12.5abc", field: "usd")) {
            XCTAssertEqual($0 as? PersistenceError, .corruptRecord(field: "usd"))
        }
    }

    // MARK: - Atomicity and idempotency

    func testFailedSaveRollsBackEverything() async throws {
        let before = try await repository.loadWallet()
        let (trade, after) = try plan(.buy, "0.01", at: "50000", second: 1, from: before)
        await store.setBeforeSave { throw MockError(name: "disk full") }

        do {
            try await repository.execute(trade, resulting: after)
            XCTFail("Expected the save to fail")
        } catch {
            XCTAssertEqual(error as? MockError, MockError(name: "disk full"))
        }

        let walletAfterFailure = try await repository.loadWallet()
        let ledgerAfterFailure = try await repository.ledger()
        let integrity = try await repository.verifyIntegrity()
        XCTAssertEqual(walletAfterFailure, before)
        XCTAssertEqual(ledgerAfterFailure, [])
        XCTAssertEqual(integrity, .valid)

        // The rolled-back trade is not saved by the next successful write either.
        await store.setBeforeSave(nil)
        let (other, otherAfter) = try plan(.buy, "0.02", at: "50000", second: 2, from: before)
        try await repository.execute(other, resulting: otherAfter)
        let ledger = try await makeRepository(store: PortfolioStore(modelContainer: container)).ledger()
        XCTAssertEqual(ledger, [other])
    }

    func testSigningFailureRollsBack() async throws {
        let before = try await repository.loadWallet()
        let (trade, after) = try plan(.buy, "0.01", at: "50000", second: 1, from: before)
        let lockedKeychain = MockKeychainStore()
        lockedKeychain.fail(with: .interactionNotAllowed)
        let lockedSigner = HMACLedgerSigner(keychain: lockedKeychain)
        let lockedRepository = SwiftDataPortfolioRepository(store: store, signer: lockedSigner, clock: clock)

        do {
            try await lockedRepository.execute(trade, resulting: after)
            XCTFail("Expected the Keychain to be locked")
        } catch {
            XCTAssertEqual(error as? KeychainError, .interactionNotAllowed)
        }
        let wallet = try await repository.loadWallet()
        let ledger = try await repository.ledger()
        XCTAssertEqual(wallet, before)
        XCTAssertEqual(ledger, [])
    }

    func testDuplicateClientOrderIdIsRejected() async throws {
        let (trades, wallet) = try await executeTrades(1)
        let first = try XCTUnwrap(trades.first)
        let replay = Trade(
            id: UUID(),
            clientOrderId: first.clientOrderId,
            side: .buy,
            price: first.price,
            btcQuantity: first.btcQuantity,
            usdNotional: first.usdNotional,
            fee: first.fee,
            executedAt: first.executedAt,
            priceSourceTradeId: first.priceSourceTradeId,
            usdBalanceAfter: .zero,
            btcBalanceAfter: .zero
        )

        do {
            try await repository.execute(replay, resulting: .initial)
            XCTFail("Expected a duplicate")
        } catch {
            XCTAssertEqual(error as? PersistenceError, .duplicateOrder)
        }
        let ledger = try await repository.ledger()
        let reloaded = try await repository.loadWallet()
        XCTAssertEqual(ledger.count, 1)
        XCTAssertEqual(reloaded, wallet)
    }

    func testExecuteWithoutAWalletFails() async throws {
        let trade = try TestData.trade(.buy, quantity: "0.01", at: "50000", secondsAfterReference: 0)
        do {
            try await repository.execute(trade, resulting: .initial)
            XCTFail("Expected walletMissing")
        } catch {
            XCTAssertEqual(error as? PersistenceError, .walletMissing)
        }
    }

    // MARK: - Ledger

    func testLedgerPagesNewestFirstInFifties() async throws {
        let (trades, _) = try await executeTrades(120)
        let newestFirst = trades.reversed().map(\.id)

        let page0 = try await repository.trades(limit: 50, offset: 0)
        let page1 = try await repository.trades(limit: 50, offset: 50)
        let page2 = try await repository.trades(limit: 50, offset: 100)
        let page3 = try await repository.trades(limit: 50, offset: 150)

        XCTAssertEqual(page0.count, 50)
        XCTAssertEqual(page1.count, 50)
        XCTAssertEqual(page2.count, 20)
        XCTAssertEqual(page3, [])
        XCTAssertEqual((page0 + page1 + page2).map(\.id), Array(newestFirst))
        let oldestFirst = try await repository.ledger()
        XCTAssertEqual(oldestFirst.map(\.id), trades.map(\.id))
    }

    func testTradesWithTheSameTimeKeepInsertionOrder() async throws {
        var wallet = try await repository.loadWallet()
        var ids: [UUID] = []
        for _ in 0..<3 {
            let (trade, next) = try plan(.buy, "0.001", at: "50000", second: 0, from: wallet)
            try await repository.execute(trade, resulting: next)
            ids.append(trade.id)
            wallet = next
        }
        let page = try await repository.trades(limit: 50, offset: 0)
        XCTAssertEqual(page.map(\.id), ids.reversed())
    }

    // MARK: - Reset and changes

    func testResetClearsLedgerAndRestoresInitialWallet() async throws {
        try await executeTrades(5)
        var changes = repository.changes().makeAsyncIterator()

        try await repository.reset(to: .initial)

        _ = try await changes.nextValue()
        let wallet = try await repository.loadWallet()
        let ledger = try await repository.ledger()
        let integrity = try await repository.verifyIntegrity()
        XCTAssertEqual(wallet, .initial)
        XCTAssertEqual(ledger, [])
        XCTAssertEqual(integrity, .valid)
    }

    func testChangesFireAfterWritesWithoutReplay() async throws {
        try await executeTrades(1)
        var changes = repository.changes().makeAsyncIterator()
        try await executeTrades(1)
        _ = try await changes.nextValue()

        let late = Task { [repository] in
            var iterator = repository.changes().makeAsyncIterator()
            return await iterator.next() != nil
        }
        try await Task.sleep(for: .milliseconds(50))
        late.cancel()
        let lateReceivedValue = await late.value
        XCTAssertFalse(lateReceivedValue, "a late subscriber does not get a stale change")
    }

    // MARK: - Snapshot

    func testSnapshotIsUpsertedAsOneRow() async throws {
        let first = PortfolioSnapshot(wallet: .initial, price: try price("50000"), takenAt: TestData.referenceDate)
        let second = PortfolioSnapshot(
            wallet: try wallet(usd: "5000", btc: "0.1"),
            price: try price("51234.56"),
            takenAt: TestData.referenceDate.addingTimeInterval(60)
        )

        let empty = try await repository.latestSnapshot()
        XCTAssertNil(empty)
        try await repository.saveSnapshot(first)
        try await repository.saveSnapshot(second)

        let latest = try await repository.latestSnapshot()
        XCTAssertEqual(latest, second)
        let rows = try ModelContext(container).fetchCount(FetchDescriptor<PortfolioSnapshotRecord>())
        XCTAssertEqual(rows, 1)
    }
}

// MARK: - Integrity

extension PortfolioPersistenceTests {
    func testIntegrityIsValidAfterNormalUse() async throws {
        let empty = try await repository.verifyIntegrity()
        XCTAssertEqual(empty, .valid)
        try await executeTrades(4)
        let relaunched = try await makeRepository(store: PortfolioStore(modelContainer: container)).verifyIntegrity()
        XCTAssertEqual(relaunched, .valid)
    }

    func testEditedBalanceIsDetectedAndRebuiltFromLedger() async throws {
        let (_, expected) = try await executeTrades(3)
        try tamper { context in
            let record = try XCTUnwrap(try context.fetch(FetchDescriptor<WalletRecord>()).first)
            record.usd = "1000000"
        }

        let relaunched = makeRepository(store: PortfolioStore(modelContainer: container))
        let integrity = try await relaunched.verifyIntegrity()
        XCTAssertEqual(integrity, .mismatch)

        var changes = relaunched.changes().makeAsyncIterator()
        let rebuilt = try await relaunched.rebuildWalletFromLedger()
        _ = try await changes.nextValue()
        let afterRebuild = try await relaunched.verifyIntegrity()
        XCTAssertEqual(rebuilt, expected)
        XCTAssertEqual(afterRebuild, .valid)
    }

    func testDeletedTradeIsDetected() async throws {
        try await executeTrades(3)
        try tamper { context in
            let trades = try context.fetch(FetchDescriptor<TradeRecord>(sortBy: [SortDescriptor(\.sequence)]))
            context.delete(try XCTUnwrap(trades.first))
        }
        let integrity = try await makeRepository(store: PortfolioStore(modelContainer: container)).verifyIntegrity()
        XCTAssertEqual(integrity, .mismatch)
    }

    func testLostKeyIsTreatedAsMismatch() async throws {
        try await executeTrades(1)
        let otherDevice = SwiftDataPortfolioRepository(
            store: PortfolioStore(modelContainer: container),
            signer: HMACLedgerSigner(keychain: MockKeychainStore()),
            clock: clock
        )
        let integrity = try await otherDevice.verifyIntegrity()
        XCTAssertEqual(integrity, .mismatch)
    }

    func testMissingSealIsAMismatch() async throws {
        _ = try await repository.loadWallet()
        try tamper { context in
            try XCTUnwrap(try context.fetch(FetchDescriptor<WalletRecord>()).first).seal = nil
        }
        let integrity = try await makeRepository(store: PortfolioStore(modelContainer: container)).verifyIntegrity()
        XCTAssertEqual(integrity, .mismatch)
    }

    /// Edits the database behind the app's back, like a tampered or corrupted file.
    private func tamper(_ edit: (ModelContext) throws -> Void) throws {
        let context = ModelContext(container)
        try edit(context)
        try context.save()
    }
}
