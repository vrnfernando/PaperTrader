import XCTest
@testable import PaperTrader

final class TradingEngineTests: XCTestCase {
    private let clock = FixedClock()
    private let repository = MockPortfolioRepository()
    private let marketData = MockMarketDataRepository()

    override func setUpWithError() throws {
        let rules = try TestData.btcusdtRules()
        marketData.state.withLock { $0.rules = rules }
    }

    private func makeEngine(config: TradingConfig = .standard, connected: Bool = true) async -> TradingEngine {
        let engine = TradingEngine(repository: repository, marketData: marketData, clock: clock, config: config)
        await engine.setStreamConnected(connected)
        return engine
    }

    private func request(
        _ side: OrderSide,
        _ input: OrderInput,
        at priceText: String = "50000",
        receivedSecondsAgo age: Int = 0,
        id: UUID = UUID()
    ) throws -> OrderRequest {
        OrderRequest(
            clientOrderId: id,
            side: side,
            input: input,
            quote: PriceQuote(price: try price(priceText), tradeId: 42, receivedAt: clock.uptime - .seconds(age))
        )
    }

    private func execute(_ engine: TradingEngine, _ request: OrderRequest) async -> Result<Trade, TradingError> {
        await Self.run(engine, request)
    }

    private static func run(_ engine: TradingEngine, _ request: OrderRequest) async -> Result<Trade, TradingError> {
        do throws(TradingError) {
            return .success(try await engine.execute(request))
        } catch {
            return .failure(error)
        }
    }

    private func expectFailure(
        _ result: Result<Trade, TradingError>,
        _ expected: TradingError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case .failure(let error) = result else { return XCTFail("Expected \(expected)", file: file, line: line) }
        XCTAssertEqual(error, expected, file: file, line: line)
    }

    // MARK: - Happy paths

    func testBuyWithExactUSDAmount() async throws {
        let engine = await makeEngine()
        let trade = try await engine.execute(try request(.buy, .usd(try usd("250"))))

        XCTAssertEqual(trade.btcQuantity, try btc("0.005"))
        XCTAssertEqual(trade.usdNotional, try usd("250"))
        XCTAssertEqual(trade.price, try price("50000"))
        XCTAssertEqual(trade.priceSourceTradeId, 42)
        XCTAssertEqual(trade.executedAt, clock.now)
        let wallet = try await repository.loadWallet()
        XCTAssertEqual(wallet, try PaperTraderTests.wallet(usd: "9750", btc: "0.005"))
    }

    func testBuyRoundsQuantityDownAndNeverOverspends() async throws {
        let engine = await makeEngine()
        let trade = try await engine.execute(try request(.buy, .usd(try usd("100")), at: "60123.45"))

        XCTAssertEqual(trade.btcQuantity, try btc("0.00166"))
        XCTAssertEqual(trade.usdNotional, try usd("99.804927"))
        XCTAssertLessThanOrEqual(trade.usdNotional, try usd("100"))
        XCTAssertEqual(trade.usdBalanceAfter, try usd("9900.195073"))
    }

    func testBuyByBTCQuantity() async throws {
        let engine = await makeEngine()
        let trade = try await engine.execute(try request(.buy, .btc(try btc("0.01"))))

        XCTAssertEqual(trade.usdNotional, try usd("500"))
        let wallet = try await repository.loadWallet()
        XCTAssertEqual(wallet, try PaperTraderTests.wallet(usd: "9500", btc: "0.01"))
    }

    func testSellMaxLeavesExactlyZeroBTC() async throws {
        let config = try XCTUnwrap(TradingConfig(feeRate: try dec("0.001"), maxQuoteAge: .seconds(5)))
        let engine = await makeEngine(config: config)
        _ = try await engine.execute(try request(.buy, .usd(try usd("1234.56")), at: "61234.57"))
        let held = try await repository.loadWallet()
        XCTAssertFalse(held.btc.isZero)

        let input = OrderSizing.input(for: .max, side: .sell, wallet: held, rules: try TestData.btcusdtRules())
        let sale = try await engine.execute(try request(.sell, input, at: "62000.01"))

        let wallet = try await repository.loadWallet()
        XCTAssertEqual(sale.btcQuantity, held.btc)
        XCTAssertTrue(wallet.btc.isZero)
        XCTAssertEqual(wallet.btc.value, 0, "no dust")
        XCTAssertEqual(wallet.usd, held.usd + sale.usdNotional - sale.fee)
    }

    func testFeeIsChargedInUSDOnBothSides() async throws {
        let config = try XCTUnwrap(TradingConfig(feeRate: try dec("0.001"), maxQuoteAge: .seconds(5)))
        let engine = await makeEngine(config: config)
        let buy = try await engine.execute(try request(.buy, .btc(try btc("0.1"))))
        let sell = try await engine.execute(try request(.sell, .btc(try btc("0.1"))))

        XCTAssertEqual(buy.fee, try usd("5"))
        XCTAssertEqual(sell.fee, try usd("5"))
        let wallet = try await repository.loadWallet()
        XCTAssertEqual(wallet, try PaperTraderTests.wallet(usd: "9990", btc: "0"))
    }

    // MARK: - Validation

    func testInsufficientUSD() async throws {
        let engine = await makeEngine()
        let result = await execute(engine, try request(.buy, .btc(try btc("1"))))
        expectFailure(result, .insufficientUSD(required: try usd("50000"), available: try usd("10000")))
    }

    func testInsufficientBTC() async throws {
        let engine = await makeEngine()
        let result = await execute(engine, try request(.sell, .btc(try btc("0.1"))))
        expectFailure(result, .insufficientBTC(required: try btc("0.1"), available: .zero))
    }

    func testBelowMinNotional() async throws {
        let engine = await makeEngine()
        let result = await execute(engine, try request(.buy, .usd(try usd("4"))))
        expectFailure(result, .notionalBelowMinimum(minimum: try usd("5")))
    }

    func testBelowMinQuantityAfterStepRounding() async throws {
        let rules = SymbolRules(
            symbol: "BTCUSDT",
            tickSize: try dec("0.01"),
            minQuantity: try btc("0.0001"),
            maxQuantity: try btc("9000"),
            stepSize: try dec("0.00001"),
            minNotional: try usd("1"),
            maxNotional: nil
        )
        let engine = await makeEngine()
        await engine.updateRules(rules)
        // 0.000099 rounds down to 0.00009, below the 0.0001 minimum.
        let result = await execute(engine, try request(.buy, .btc(try btc("0.000099"))))
        expectFailure(result, .quantityBelowMinimum(minimum: try btc("0.0001")))
    }

    func testStaleQuoteIsRejected() async throws {
        let engine = await makeEngine()
        let fresh = try request(.buy, .usd(try usd("100")))
        clock.advance(seconds: 5)
        _ = try await engine.execute(fresh)

        let old = try request(.buy, .usd(try usd("100")))
        clock.advance(seconds: 6)
        let result = await execute(engine, old)

        expectFailure(result, .stalePrice(age: .seconds(6)))
        XCTAssertEqual(repository.state.current.trades.count, 1)
    }

    func testDisconnectedStreamIsRejected() async throws {
        let engine = await makeEngine(connected: false)
        let result = await execute(engine, try request(.buy, .usd(try usd("100"))))
        expectFailure(result, .streamDisconnected)
    }

    func testFollowsStreamConnectionState() async throws {
        let stream = MockLiveMarketStream()
        let engine = await makeEngine(connected: false)
        await engine.observeStream(stream)

        stream.send(.connected)
        try await waitUntil("connected") { await engine.streamIsConnected }
        _ = try await engine.execute(try request(.buy, .usd(try usd("100"))))

        stream.send(.reconnecting(attempt: 1))
        try await waitUntil("disconnected") { await !engine.streamIsConnected }
        let result = await execute(engine, try request(.buy, .usd(try usd("100"))))
        expectFailure(result, .streamDisconnected)
        await engine.stopObservingStream()
    }

    func testMissingRulesFailTheOrder() async throws {
        marketData.state.withLock { $0.rules = nil }
        let engine = await makeEngine()
        let result = await execute(engine, try request(.buy, .usd(try usd("100"))))
        expectFailure(result, .rulesUnavailable)
    }

    // MARK: - Idempotency and atomicity

    func testDuplicateClientOrderIdExecutesOnce() async throws {
        let engine = await makeEngine()
        let order = try request(.buy, .usd(try usd("100")))

        _ = try await engine.execute(order)
        let again = await execute(engine, order)

        expectFailure(again, .duplicateOrder)
        XCTAssertEqual(repository.state.current.trades.count, 1)
    }

    func testConcurrentDuplicatesExecuteOnce() async throws {
        repository.state.withLock { $0.yieldsDuringCalls = true }
        let engine = await makeEngine()
        let order = try request(.buy, .usd(try usd("100")))

        let results = await withTaskGroup(of: Result<Trade, TradingError>.self) { group in
            for _ in 0..<10 { group.addTask { await Self.run(engine, order) } }
            return await group.reduce(into: []) { $0.append($1) }
        }

        XCTAssertEqual(results.filter { (try? $0.get()) != nil }.count, 1)
        XCTAssertEqual(repository.state.current.trades.count, 1)
    }

    func testFailedSaveLeavesWalletUnchangedAndAllowsRetry() async throws {
        repository.state.withLock { $0.executeError = MockError(name: "disk full") }
        let engine = await makeEngine()
        let order = try request(.buy, .usd(try usd("100")))

        let failed = await execute(engine, order)
        expectFailure(failed, .persistenceFailed)
        let unchanged = try await repository.loadWallet()
        XCTAssertEqual(unchanged, .initial)

        repository.state.withLock { $0.executeError = nil }
        _ = try await engine.execute(order)
        XCTAssertEqual(repository.state.current.trades.count, 1)
    }

    func testUnreadableWalletFailsTheOrder() async throws {
        repository.state.withLock { $0.loadError = MockError(name: "corrupt") }
        let engine = await makeEngine()
        let result = await execute(engine, try request(.buy, .usd(try usd("100"))))
        expectFailure(result, .persistenceFailed)
    }

    // MARK: - Concurrency

    func testConcurrentOrdersNeverOverspendAndConserveValue() async throws {
        repository.state.withLock { $0.yieldsDuringCalls = true }
        let config = try XCTUnwrap(TradingConfig(feeRate: try dec("0.001"), maxQuoteAge: .seconds(5)))
        let engine = await makeEngine(config: config)
        let requests = try (0..<100).map { index -> OrderRequest in
            index % 3 == 0
                ? try request(.sell, .btc(try btc("0.01")))
                : try request(.buy, .usd(try usd("\(150 + index * 7).5")))
        }

        let results = await withTaskGroup(of: Result<Trade, TradingError>.self) { group in
            for order in requests { group.addTask { await Self.run(engine, order) } }
            return await group.reduce(into: []) { $0.append($1) }
        }

        let trades = repository.state.current.trades
        let wallet = try await repository.loadWallet()
        let failures = results.compactMap { result -> TradingError? in
            if case .failure(let error) = result { return error }
            return nil
        }
        XCTAssertEqual(trades.count + failures.count, 100)
        XCTAssertGreaterThan(trades.count, 0)
        for failure in failures {
            switch failure {
            case .insufficientUSD, .insufficientBTC: continue
            default: XCTFail("Unexpected \(failure)")
            }
        }

        let mark = try price("50000")
        let fees = trades.reduce(Money.zero) { $0 + $1.fee }
        XCTAssertEqual(Wallet.initial.totalValue(at: mark), wallet.totalValue(at: mark) + fees, "value is conserved")
        XCTAssertEqual(try LedgerReplay.wallet(replaying: trades, from: .initial), wallet, "ledger matches balances")
        XCTAssertEqual(trades.last?.usdBalanceAfter, wallet.usd)
        XCTAssertEqual(trades.last?.btcBalanceAfter, wallet.btc)
    }

    // MARK: - Reset

    func testResetGoesThroughTheEngine() async throws {
        let engine = await makeEngine()
        _ = try await engine.execute(try request(.buy, .usd(try usd("100"))))

        try await DefaultResetAccountUseCase(resetter: engine).execute()

        XCTAssertEqual(repository.state.current.resetTargets, [.initial])
        let wallet = try await repository.loadWallet()
        XCTAssertEqual(wallet, .initial)
    }

    func testRebuildGoesThroughTheEngine() async throws {
        let engine = await makeEngine()
        _ = try await engine.execute(try request(.buy, .btc(try btc("0.01"))))
        repository.state.withLock { $0.wallet = .initial }

        let rebuilt = try await engine.rebuildWalletFromLedger()

        XCTAssertEqual(rebuilt, try PaperTraderTests.wallet(usd: "9500", btc: "0.01"))
    }
}
