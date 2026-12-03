import Foundation
import Observation

/// The History screen: the ledger, newest first, grouped by day, 50 trades per page.
@MainActor
@Observable
final class HistoryViewModel {
    struct DaySection: Identifiable, Equatable {
        let day: Date
        let trades: [Trade]
        var id: Date { day }
    }

    enum State: Equatable {
        case loading
        case empty
        case loaded([DaySection])
        case failed(String)
    }

    static let pageSize = 50

    private(set) var state: State = .loading
    private(set) var hasMore = false

    @ObservationIgnored private let repository: any PortfolioRepository
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var trades: [Trade] = []
    @ObservationIgnored private var isLoadingPage = false

    init(repository: any PortfolioRepository, calendar: Calendar = .autoupdatingCurrent) {
        self.repository = repository
        self.calendar = calendar
    }

    /// Loads the first page, then reloads whenever the ledger changes. Call from `.task {}`.
    func run() async {
        let changes = repository.changes()
        await reload()
        for await _ in changes { await reload() }
    }

    func reload() async {
        do {
            let page = try await repository.trades(limit: Self.pageSize, offset: 0)
            trades = page
            hasMore = page.count == Self.pageSize
            publish()
        } catch {
            state = .failed(String(localized: "Your trade history couldn't be loaded."))
        }
    }

    /// Appends the next page. Called when the last row appears.
    func loadMore() async {
        guard hasMore, !isLoadingPage else { return }
        isLoadingPage = true
        defer { isLoadingPage = false }
        do {
            let page = try await repository.trades(limit: Self.pageSize, offset: trades.count)
            let known = Set(trades.map(\.id))
            trades += page.filter { !known.contains($0.id) }
            hasMore = page.count == Self.pageSize
            publish()
        } catch {
            hasMore = false
        }
    }

    private func publish() {
        guard !trades.isEmpty else {
            state = .empty
            return
        }
        var sections: [DaySection] = []
        for trade in trades {
            let day = calendar.startOfDay(for: trade.executedAt)
            if let last = sections.last, last.day == day {
                sections[sections.count - 1] = DaySection(day: day, trades: last.trades + [trade])
            } else {
                sections.append(DaySection(day: day, trades: [trade]))
            }
        }
        state = .loaded(sections)
    }
}
