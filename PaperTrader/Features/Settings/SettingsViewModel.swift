import Foundation
import Observation

/// The Settings screen: reset account, app lock preference, about.
@MainActor
@Observable
final class SettingsViewModel {
    enum ResetState: Equatable {
        case idle
        case confirming
        case resetting
    }

    private(set) var resetState: ResetState = .idle
    private(set) var isAppLockEnabled = false
    var message: String?
    let environment: AppEnvironment

    @ObservationIgnored private let resetAccount: any ResetAccountUseCase
    @ObservationIgnored private let secureSettings: SecureSettings

    init(resetAccount: any ResetAccountUseCase, secureSettings: SecureSettings, environment: AppEnvironment) {
        self.resetAccount = resetAccount
        self.secureSettings = secureSettings
        self.environment = environment
    }

    var dataSource: String {
        environment == .mock
            ? String(localized: "Market data: simulated (Mock environment)")
            : String(localized: "Market data: Binance public API")
    }

    func load() {
        isAppLockEnabled = (try? secureSettings.isAppLockEnabled()) ?? false
    }

    func setAppLock(_ enabled: Bool) {
        do {
            try secureSettings.setAppLockEnabled(enabled)
            isAppLockEnabled = enabled
        } catch {
            message = String(localized: "The setting couldn't be saved. Unlock your device and try again.")
        }
    }

    func requestReset() {
        resetState = .confirming
    }

    func cancelReset() {
        resetState = .idle
    }

    func confirmReset() async {
        guard resetState == .confirming else { return }
        resetState = .resetting
        do {
            try await resetAccount.execute()
            message = String(localized: "Account reset to $10,000.00.")
        } catch {
            message = String(localized: "The account couldn't be reset. Please try again.")
        }
        resetState = .idle
    }
}
