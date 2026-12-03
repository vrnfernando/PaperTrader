import Foundation
import Security

enum KeychainError: Error, Hashable, Sendable {
    /// `errSecInteractionNotAllowed`: the device is locked and the item is not yet readable.
    /// Try again after the user unlocks.
    case interactionNotAllowed
    /// The item exists but holds no data.
    case unexpectedData
    case unexpectedStatus(OSStatus)
}

/// Generic-password items keyed by name. A missing item reads as `nil`.
protocol KeychainStore: Sendable {
    func data(forKey key: String) throws(KeychainError) -> Data?
    /// Adds the item, or updates it when it already exists.
    func set(_ data: Data, forKey key: String) throws(KeychainError)
    /// Removing a missing item is not an error.
    func removeValue(forKey key: String) throws(KeychainError)
}

/// The Security framework calls `SystemKeychainStore` makes. Injected so tests can return any status.
struct KeychainAPI: Sendable {
    var add: @Sendable (_ attributes: [String: Any]) -> OSStatus
    var update: @Sendable (_ query: [String: Any], _ changes: [String: Any]) -> OSStatus
    var copyData: @Sendable (_ query: [String: Any]) -> (OSStatus, Data?)
    var delete: @Sendable (_ query: [String: Any]) -> OSStatus

    static let system = KeychainAPI(
        add: { SecItemAdd($0 as CFDictionary, nil) },
        update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
        copyData: { query in
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result as? Data)
        },
        delete: { SecItemDelete($0 as CFDictionary) }
    )
}

/// `KeychainStore` over `kSecClassGenericPassword`. Items are readable after the first unlock and
/// never leave this device (no iCloud Keychain, not restored from backups to another device).
struct SystemKeychainStore: KeychainStore {
    static let defaultService = "com.nextventures.PaperTrader"

    private let service: String
    private let api: KeychainAPI

    init(service: String = Self.defaultService, api: KeychainAPI = .system) {
        self.service = service
        self.api = api
    }

    func data(forKey key: String) throws(KeychainError) -> Data? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = api.copyData(query)
        switch status {
        case errSecSuccess:
            guard let data else { throw .unexpectedData }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw Self.error(for: status)
        }
    }

    func set(_ data: Data, forKey key: String) throws(KeychainError) {
        var attributes = baseQuery(key)
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = api.add(attributes)
        switch status {
        case errSecSuccess:
            return
        case errSecDuplicateItem:
            let changes: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
            let updateStatus = api.update(baseQuery(key), changes)
            guard updateStatus == errSecSuccess else { throw Self.error(for: updateStatus) }
        default:
            throw Self.error(for: status)
        }
    }

    func removeValue(forKey key: String) throws(KeychainError) {
        let status = api.delete(baseQuery(key))
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(for: status) }
    }

    private func baseQuery(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecUseDataProtectionKeychain as String: true
        ]
    }

    private static func error(for status: OSStatus) -> KeychainError {
        status == errSecInteractionNotAllowed ? .interactionNotAllowed : .unexpectedStatus(status)
    }
}
