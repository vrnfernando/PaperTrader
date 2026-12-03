import Foundation
import Observation

/// The Portfolio screen: balances, live value, P&L and allocation.
@MainActor
@Observable
final class PortfolioViewModel {
    enum State: Equatable {
        case loading
        case loaded(Portfolio)
        case failed(String)
    }

    private(set) var state: State = .loading

    @ObservationIgnored private let observePortfolio: any ObservePortfolioUseCase

    init(observePortfolio: any ObservePortfolioUseCase) {
        self.observePortfolio = observePortfolio
    }

    /// Follows the portfolio until cancelled. Call from `.task {}`.
    func run() async {
        do {
            for try await portfolio in observePortfolio.execute() {
                state = .loaded(portfolio)
            }
        } catch is CancellationError {
            return
        } catch {
            state = .failed(String(localized: "Your balances couldn't be loaded."))
        }
    }
}

extension Portfolio {
    /// Share of total value held in BTC, 0…1, when a price is known.
    var btcAllocation: Double? {
        guard let btcValue, let totalValue, totalValue > .zero else { return nil }
        return NSDecimalNumber(decimal: btcValue.amount / totalValue.amount).doubleValue
    }
}
