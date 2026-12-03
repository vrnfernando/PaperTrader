import SwiftData
import XCTest
@testable import PaperTrader

/// `TradingEngine` over the real SwiftData repository (in memory).
final class TradingEngineIntegrationTests: XCTestCase {
    // swiftlint:disable:next implicitly_unwrapped_optional
    private var container: ModelContainer!
    private let clock = FixedClock()
    private let keychain = MockKeychainStore()
    private let marketData = MockMarketDataRepository()
    private lazy var store = PortfolioStore(modelContainer: container)

    override func setUpWithError() throws {
        container = try PersistenceStack.makeContainer(inMemory: true)
        let rules = try TestData.btcusdtRules()
        marketData.state.withLock { $0.rules = rules }
    }

    private func makeRepository() -> SwiftDataPortfolioRepository {
        SwiftDataPortfolioRepository(store: store, signer: HMACLedgerSigner(keychain: keychain), clock: clock)
    }

    private func makeEngine(_ repository: SwiftDataPortfolioRepository, feeRate: String = "0.001") async throws -> TradingEngine {
        let config = try XCTUnwrap(TradingConfig(feeRate: try dec(feeRate), maxQuoteAge: .seconds(5)))
        let engine = TradingEngine(repository: repository, marketData: marketData, clock: clock, config: config)
        await engine.setStreamConnected(true)
        return engine
    }

    private func order(_ side: OrderSide, _ input: OrderInput, id: UUID = UUID()) throws -> OrderRequest {
        OrderRequest(
            clientOrderId: id,
            side: side,
            input: input,
            quote: PriceQuote(price: try price("50000"), tradeId: 7, receivedAt: clock.uptime)
        )
    }

    func testHundredConcurrentOrdersConserveValueOnDisk() async throws {
        let repository = makeRepository()
        let engine = try await makeEngine(repository)
        let orders = try (0..<100).map { index -> OrderRequest in
            index.isMultiple(of: 4)
                ? try order(.sell, .btc(try btc("0.004")))
                : try order(.buy, .usd(try usd("\(90 + index * 3).25")))
        }

        let succeeded = await withTaskGroup(of: Bool.self) { group in
            for request in orders {
                group.addTask { (try? await engine.execute(request)) != nil }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }

        let relaunched = makeRepository()
        let wallet = try await relaunched.loadWallet()
        let ledger = try await relaunched.ledger()
        let integrity = try await relaunched.verifyIntegrity()
        let mark = try price("50000")
        let fees = ledger.reduce(Money.zero) { $0 + $1.fee }

        XCTAssertEqual(ledger.count, succeeded)
        XCTAssertGreaterThan(succeeded, 50)
        XCTAssertEqual(Wallet.initial.totalValue(at: mark), wallet.totalValue(at: mark) + fees)
        XCTAssertEqual(try LedgerReplay.wallet(replaying: ledger, from: .initial), wallet)
        XCTAssertEqual(integrity, .valid)
    }

    func testDuplicateIsRejectedAfterRelaunch() async throws {
        let request = try order(.buy, .usd(try usd("100")))
        _ = try await makeEngine(makeRepository()).execute(request)

        let relaunchedEngine = try await makeEngine(makeRepository())
        do {
            _ = try await relaunchedEngine.execute(request)
            XCTFail("Expected a duplicate")
        } catch {
            XCTAssertEqual(error, .duplicateOrder)
        }
        let ledger = try await makeRepository().ledger()
        XCTAssertEqual(ledger.count, 1)
    }

    func testFailedSaveLeavesDiskUnchanged() async throws {
        let repository = makeRepository()
        let engine = try await makeEngine(repository)
        _ = try await engine.execute(try order(.buy, .usd(try usd("100"))))
        let before = try await repository.loadWallet()
        let second = try order(.buy, .usd(try usd("200")))
        await store.setBeforeSave { throw MockError(name: "disk full") }

        do {
            _ = try await engine.execute(second)
            XCTFail("Expected a failure")
        } catch {
            XCTAssertEqual(error, .persistenceFailed)
        }

        await store.setBeforeSave(nil)
        let relaunched = makeRepository()
        let wallet = try await relaunched.loadWallet()
        let ledger = try await relaunched.ledger()
        let integrity = try await relaunched.verifyIntegrity()
        XCTAssertEqual(wallet, before)
        XCTAssertEqual(ledger.count, 1)
        XCTAssertEqual(integrity, .valid)
    }
}
