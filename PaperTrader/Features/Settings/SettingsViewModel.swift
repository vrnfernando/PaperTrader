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
    @ObservationIgnored private let authenticator: any DeviceAuthenticating

    init(
        resetAccount: any ResetAccountUseCase,
        secureSettings: SecureSettings,
        authenticator: any DeviceAuthenticating,
        environment: AppEnvironment
    ) {
        self.resetAccount = resetAccount
        self.secureSettings = secureSettings
        self.authenticator = authenticator
        self.environment = environment
    }

    /// "Require Face ID", "Require Touch ID", … for this device.
    var appLockTitle: String {
        switch authenticator.availability() {
        case .faceID: String(localized: "Require Face ID")
        case .touchID: String(localized: "Require Touch ID")
        case .opticID: String(localized: "Require Optic ID")
        case .passcodeOnly, .unavailable: String(localized: "Require Passcode")
        }
    }

    var dataSource: String {
        environment == .mock
            ? String(localized: "Market data: simulated (Mock environment)")
            : String(localized: "Market data: Binance public API")
    }

    func load() {
        isAppLockEnabled = (try? secureSettings.isAppLockEnabled()) ?? false
    }

    /// Turning the lock on needs a passcode on the device and the owner's confirmation, so the
    /// user can't lock themselves out by accident.
    func setAppLock(_ enabled: Bool) async {
        if enabled {
            guard authenticator.availability() != .unavailable else {
                message = String(localized: "Set a device passcode in the Settings app to use App Lock.")
                return
            }
            guard await authenticator.authenticate(reason: String(localized: "Turn on App Lock")) else { return }
        }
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
