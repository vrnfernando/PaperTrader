import Foundation

/// Small settings kept in the Keychain rather than `UserDefaults`, so they stay on this device and
/// cannot be edited through a backup.
struct SecureSettings: Sendable {
    static let installationIDKey = "installation-id"
    static let appLockKey = "app-lock-enabled"

    private let keychain: any KeychainStore

    init(keychain: any KeychainStore) {
        self.keychain = keychain
    }

    /// A random identifier created on first call. Used for diagnostics only; never sent anywhere.
    func installationID() throws(KeychainError) -> UUID {
        if let data = try keychain.data(forKey: Self.installationIDKey),
           let text = String(bytes: data, encoding: .utf8),
           let id = UUID(uuidString: text) {
            return id
        }
        let id = UUID()
        try keychain.set(Data(id.uuidString.utf8), forKey: Self.installationIDKey)
        return id
    }

    /// Whether Face ID / Touch ID guards the app. Off until the user turns it on.
    func isAppLockEnabled() throws(KeychainError) -> Bool {
        try keychain.data(forKey: Self.appLockKey) == Data([1])
    }

    func setAppLockEnabled(_ enabled: Bool) throws(KeychainError) {
        try keychain.set(Data([enabled ? 1 : 0]), forKey: Self.appLockKey)
    }
}
