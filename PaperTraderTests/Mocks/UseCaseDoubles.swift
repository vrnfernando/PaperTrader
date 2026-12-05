import Foundation
@testable import PaperTrader

/// A chart loader whose responses the test releases one by one, so ordering is deterministic.
final class ControlledLoadChart: LoadChartUseCase {
    private struct Pending {
        let interval: CandleInterval
        let continuation: CheckedContinuation<ChartData, any Error>
    }

    private let pending = Locked<[Pending]>([])
    private let requested = Locked<[CandleInterval]>([])

    var requests: [CandleInterval] { requested.current }
    var pendingCount: Int { pending.current.count }

    func execute(interval: CandleInterval) async throws -> ChartData {
        requested.withLock { $0.append(interval) }
        return try await withCheckedThrowingContinuation { continuation in
            pending.withLock { $0.append(Pending(interval: interval, continuation: continuation)) }
        }
    }

    /// Completes the oldest pending request for `interval`.
    func respond(_ interval: CandleInterval, with result: Result<ChartData, any Error>) {
        let next: Pending? = pending.withLock { list in
            guard let index = list.firstIndex(where: { $0.interval == interval }) else { return nil }
            return list.remove(at: index)
        }
        next?.continuation.resume(with: result)
    }
}

/// An order executor that records requests and returns a configured outcome.
final class StubExecuteOrder: ExecuteMarketOrderUseCase {
    private let outcome: Locked<Result<Trade, TradingError>>
    private let received = Locked<[OrderRequest]>([])

    init(_ outcome: Result<Trade, TradingError>) {
        self.outcome = Locked(outcome)
    }

    var requests: [OrderRequest] { received.current }

    func execute(_ request: OrderRequest) async throws(TradingError) -> Trade {
        received.withLock { $0.append(request) }
        return try outcome.current.get()
    }
}

final class StubResetAccount: ResetAccountUseCase {
    private let calls = Locked(0)
    private let error: MockError?

    init(error: MockError? = nil) {
        self.error = error
    }

    var callCount: Int { calls.current }

    func execute() async throws {
        calls.withLock { $0 += 1 }
        if let error { throw error }
    }
}

/// A reset that stays in flight until the test calls `finish()`.
final class PendingResetAccount: ResetAccountUseCase {
    private let calls = Locked(0)
    private let continuation = Locked<CheckedContinuation<Void, Never>?>(nil)

    var callCount: Int { calls.current }

    func execute() async throws {
        await withCheckedContinuation { continuation in
            self.continuation.withLock { $0 = continuation }
            calls.withLock { $0 += 1 }
        }
    }

    func finish() {
        continuation.withLock { $0 }?.resume()
    }
}

/// A portfolio feed driven by the test.
final class ControlledObservePortfolio: ObservePortfolioUseCase {
    private let continuation = Locked<AsyncThrowingStream<Portfolio, any Error>.Continuation?>(nil)

    func execute() -> AsyncThrowingStream<Portfolio, any Error> {
        let (stream, continuation) = AsyncThrowingStream<Portfolio, any Error>.makeStream()
        self.continuation.withLock { $0 = continuation }
        return stream
    }

    var isSubscribed: Bool { continuation.current != nil }

    func send(_ portfolio: Portfolio) {
        continuation.current?.yield(portfolio)
    }

    func fail(_ error: any Error) {
        continuation.current?.finish(throwing: error)
    }
}

/// Device authentication with a scripted answer.
final class StubAuthenticator: DeviceAuthenticating {
    private struct State {
        var availability: DeviceAuthAvailability
        var succeeds: Bool
        var requests = 0
    }

    private let state: Locked<State>

    init(availability: DeviceAuthAvailability = .faceID, succeeds: Bool = true) {
        state = Locked(State(availability: availability, succeeds: succeeds))
    }

    var requestCount: Int { state.current.requests }

    func setSucceeds(_ succeeds: Bool) {
        state.withLock { $0.succeeds = succeeds }
    }

    func availability() -> DeviceAuthAvailability { state.current.availability }

    func authenticate(reason _: String) async -> Bool {
        state.withLock {
            $0.requests += 1
            return $0.succeeds
        }
    }
}

final class StubLedgerRecoverer: LedgerRecovering {
    private let calls = Locked(0)
    private let error: MockError?

    init(error: MockError? = nil) {
        self.error = error
    }

    var callCount: Int { calls.current }

    func rebuildWalletFromLedger() async throws -> Wallet {
        calls.withLock { $0 += 1 }
        if let error { throw error }
        return .initial
    }
}

extension TestData {
    static func tick(_ priceText: String, id: Int64 = 1, receivedAt: Duration) throws -> PriceTick {
        PriceTick(
            price: try price(priceText),
            quantity: try btc("0.01"),
            tradeId: id,
            tradeTime: referenceDate,
            receivedAt: receivedAt
        )
    }

    static func series(closes: [String], interval: CandleInterval = .oneMinute) throws -> CandleSeries {
        CandleSeries(try closes.enumerated().map { try candle(minute: $0.offset, close: $0.element, interval: interval) })
    }
}
