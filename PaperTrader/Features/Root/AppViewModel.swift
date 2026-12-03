import Foundation
import Observation

/// The app's lifecycle, independent of SwiftUI's `ScenePhase`.
enum AppPhase: Sendable {
    case active
    case inactive
    case background
}

/// Rebuilds balances from the ledger after a failed integrity check.
protocol LedgerRecovering: Sendable {
    func rebuildWalletFromLedger() async throws -> Wallet
}

extension TradingEngine: LedgerRecovering {}

/// App-wide state above the tabs: launch, background/foreground, app lock and ledger recovery.
@MainActor
@Observable
final class AppViewModel {
    enum LockState: Equatable {
        case unlocked
        case locked
        case authenticating
    }

    enum Recovery: Equatable {
        case none
        /// The integrity seal didn't match: ask the user to rebuild or reset.
        case needed
        case working
    }

    struct Dependencies {
        /// Seeds the wallet and starts the stream. Runs once, on launch.
        let prepare: @MainActor () async -> Void
        let stream: any LiveMarketStream
        let portfolio: any PortfolioRepository
        let recoverer: any LedgerRecovering
        let resetAccount: any ResetAccountUseCase
        let secureSettings: SecureSettings
        let authenticator: any DeviceAuthenticating
    }

    private(set) var lock: LockState = .unlocked
    private(set) var recovery: Recovery = .none
    private(set) var isInBackground = false
    var message: String?

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private let allowsAppLock: Bool
    @ObservationIgnored private var hasLaunched = false
    /// Lifecycle changes run one after another, so a quick background → active never lets
    /// `start()` overtake the `stop()` before it.
    @ObservationIgnored private var lifecycleQueue: Task<Void, Never>?

    /// `allowsAppLock` is `false` under UI tests, which cannot pass Face ID.
    init(dependencies: Dependencies, allowsAppLock: Bool = true) {
        self.dependencies = dependencies
        self.allowsAppLock = allowsAppLock
    }

    var isLockEnabled: Bool {
        allowsAppLock && ((try? dependencies.secureSettings.isAppLockEnabled()) ?? false)
    }

    /// Locks if required, prepares the data and the stream, then checks the ledger seal.
    func launch() async {
        guard !hasLaunched else { return }
        hasLaunched = true
        if isLockEnabled { lock = .locked }
        await dependencies.prepare()
        await checkIntegrity()
        await unlock()
    }

    /// Background: lock (if enabled) and close the socket. Active again: reconnect (which
    /// backfills the chart and refreshes stats) and ask to unlock.
    func handle(_ phase: AppPhase) async {
        let previous = lifecycleQueue
        let next = Task {
            await previous?.value
            await self.apply(phase)
        }
        lifecycleQueue = next
        await next.value
    }

    /// Asks for Face ID / Touch ID / passcode when locked.
    func unlock() async {
        guard lock == .locked else { return }
        lock = .authenticating
        let confirmed = await dependencies.authenticator.authenticate(reason: String(localized: "Unlock PaperTrader"))
        lock = confirmed ? .unlocked : .locked
    }

    func checkIntegrity() async {
        if (try? await dependencies.portfolio.verifyIntegrity()) == .mismatch {
            recovery = .needed
        }
    }

    /// Recomputes balances from the trade history.
    func rebuildFromLedger() async {
        guard recovery == .needed else { return }
        recovery = .working
        do {
            _ = try await dependencies.recoverer.rebuildWalletFromLedger()
            recovery = .none
            message = String(localized: "Balances rebuilt from your trade history.")
        } catch {
            recovery = .needed
            message = String(localized: "Your balances couldn't be rebuilt. You can reset the account instead.")
        }
    }

    /// Starts over with $10,000 and no history.
    func resetAfterMismatch() async {
        guard recovery == .needed else { return }
        recovery = .working
        do {
            try await dependencies.resetAccount.execute()
            recovery = .none
            message = String(localized: "Account reset to $10,000.00.")
        } catch {
            recovery = .needed
            message = String(localized: "The account couldn't be reset. Please try again.")
        }
    }

    private func apply(_ phase: AppPhase) async {
        switch phase {
        case .background:
            guard !isInBackground else { return }
            isInBackground = true
            if isLockEnabled { lock = .locked }
            await dependencies.stream.stop()
        case .active:
            guard isInBackground else { return }
            isInBackground = false
            await dependencies.stream.start()
            await unlock()
        case .inactive:
            break
        }
    }
}
