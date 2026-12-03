import Security
import XCTest
@testable import PaperTrader

final class KeychainTests: XCTestCase {
    /// Records calls and returns scripted statuses.
    private final class FakeSecurity: @unchecked Sendable {
        var addStatus = errSecSuccess
        var updateStatus = errSecSuccess
        var copyResult: (OSStatus, Data?) = (errSecItemNotFound, nil)
        var deleteStatus = errSecSuccess
        var added: [[String: Any]] = []
        var updated: [[String: Any]] = []

        var api: KeychainAPI {
            KeychainAPI(
                add: { self.added.append($0); return self.addStatus },
                update: { _, changes in self.updated.append(changes); return self.updateStatus },
                copyData: { _ in self.copyResult },
                delete: { _ in self.deleteStatus }
            )
        }
    }

    // MARK: - SystemKeychainStore status handling

    func testAddUsesThisDeviceOnlyAccessibility() throws {
        let security = FakeSecurity()
        try SystemKeychainStore(api: security.api).set(Data([1]), forKey: "k")

        XCTAssertEqual(security.added.count, 1)
        let accessibility = security.added.first?[kSecAttrAccessible as String] as? String
        XCTAssertEqual(accessibility, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertEqual(security.added.first?[kSecAttrAccount as String] as? String, "k")
        XCTAssertTrue(security.updated.isEmpty)
    }

    func testDuplicateItemIsUpdatedInstead() throws {
        let security = FakeSecurity()
        security.addStatus = errSecDuplicateItem
        try SystemKeychainStore(api: security.api).set(Data([2]), forKey: "k")

        XCTAssertEqual(security.updated.count, 1)
        XCTAssertEqual(security.updated.first?[kSecValueData as String] as? Data, Data([2]))
    }

    func testFailedUpdateAfterDuplicateThrows() {
        let security = FakeSecurity()
        security.addStatus = errSecDuplicateItem
        security.updateStatus = errSecInteractionNotAllowed
        XCTAssertThrowsError(try SystemKeychainStore(api: security.api).set(Data([2]), forKey: "k")) {
            XCTAssertEqual($0 as? KeychainError, .interactionNotAllowed)
        }
    }

    func testReadMapsStatuses() throws {
        let security = FakeSecurity()
        let store = SystemKeychainStore(api: security.api)

        XCTAssertNil(try store.data(forKey: "k"), "errSecItemNotFound reads as nil")

        security.copyResult = (errSecSuccess, Data([7]))
        XCTAssertEqual(try store.data(forKey: "k"), Data([7]))

        security.copyResult = (errSecSuccess, nil)
        XCTAssertThrowsError(try store.data(forKey: "k")) { XCTAssertEqual($0 as? KeychainError, .unexpectedData) }

        security.copyResult = (errSecInteractionNotAllowed, nil)
        XCTAssertThrowsError(try store.data(forKey: "k")) { XCTAssertEqual($0 as? KeychainError, .interactionNotAllowed) }

        security.copyResult = (errSecParam, nil)
        XCTAssertThrowsError(try store.data(forKey: "k")) { XCTAssertEqual($0 as? KeychainError, .unexpectedStatus(errSecParam)) }
    }

    func testRemovingAMissingItemSucceeds() throws {
        let security = FakeSecurity()
        security.deleteStatus = errSecItemNotFound
        try SystemKeychainStore(api: security.api).removeValue(forKey: "k")

        security.deleteStatus = errSecInteractionNotAllowed
        XCTAssertThrowsError(try SystemKeychainStore(api: security.api).removeValue(forKey: "k"))
    }

    /// The real Keychain in the simulator: add, duplicate → update, read, delete.
    func testRealKeychainRoundTrip() throws {
        let store = SystemKeychainStore(service: "com.nextventures.PaperTrader.tests.\(UUID().uuidString)")
        defer { try? store.removeValue(forKey: "item") }
        let firstWrite = Result { () throws(KeychainError) in try store.set(Data("one".utf8), forKey: "item") }
        if case .failure(.unexpectedStatus(errSecMissingEntitlement)) = firstWrite {
            throw XCTSkip("Keychain unavailable in this test host")
        }
        try firstWrite.get()

        XCTAssertEqual(try store.data(forKey: "item"), Data("one".utf8))
        try store.set(Data("two".utf8), forKey: "item")
        XCTAssertEqual(try store.data(forKey: "item"), Data("two".utf8))
        try store.removeValue(forKey: "item")
        XCTAssertNil(try store.data(forKey: "item"))
    }

    // MARK: - HMACLedgerSigner

    private func state(usd: String = "10000", btc: String = "0", trade: UUID? = nil, count: Int = 0) throws -> LedgerState {
        LedgerState(wallet: try wallet(usd: usd, btc: btc), latestTradeId: trade, tradeCount: count)
    }

    func testSignerCreatesA256BitKeyOnceAndReusesIt() throws {
        let keychain = MockKeychainStore()
        let signer = HMACLedgerSigner(keychain: keychain)
        let first = try signer.seal(try state())
        let second = try signer.seal(try state())

        XCTAssertEqual(keychain.items[HMACLedgerSigner.keyName]?.count, 32)
        XCTAssertEqual(keychain.writeCount, 1)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.count, 32, "HMAC-SHA256")

        let restarted = HMACLedgerSigner(keychain: keychain)
        XCTAssertTrue(try restarted.isValid(first, for: try state()), "the stored key survives a relaunch")
        XCTAssertEqual(keychain.writeCount, 1)
    }

    func testSealDetectsAnyChangeToTheState() throws {
        let signer = HMACLedgerSigner(keychain: MockKeychainStore())
        let trade = UUID()
        let original = try state(usd: "9500.5", btc: "0.01", trade: trade, count: 3)
        let seal = try signer.seal(original)

        XCTAssertTrue(try signer.isValid(seal, for: original))
        XCTAssertFalse(try signer.isValid(seal, for: try state(usd: "9500.51", btc: "0.01", trade: trade, count: 3)))
        XCTAssertFalse(try signer.isValid(seal, for: try state(usd: "9500.5", btc: "0.02", trade: trade, count: 3)))
        XCTAssertFalse(try signer.isValid(seal, for: try state(usd: "9500.5", btc: "0.01", trade: UUID(), count: 3)))
        XCTAssertFalse(try signer.isValid(seal, for: try state(usd: "9500.5", btc: "0.01", trade: trade, count: 2)))
        XCTAssertFalse(try signer.isValid(Data(seal.reversed()), for: original))
    }

    func testSealFromAnotherKeyIsInvalid() throws {
        let seal = try HMACLedgerSigner(keychain: MockKeychainStore()).seal(try state())
        XCTAssertFalse(try HMACLedgerSigner(keychain: MockKeychainStore()).isValid(seal, for: try state()))
    }

    func testLockedKeychainSurfacesInteractionNotAllowed() throws {
        let keychain = MockKeychainStore()
        keychain.fail(with: .interactionNotAllowed)
        XCTAssertThrowsError(try HMACLedgerSigner(keychain: keychain).seal(try state())) {
            XCTAssertEqual($0 as? KeychainError, .interactionNotAllowed)
        }
    }

    // MARK: - SecureSettings

    func testInstallationIDIsCreatedOnceAndAppLockDefaultsOff() throws {
        let keychain = MockKeychainStore()
        let settings = SecureSettings(keychain: keychain)
        let id = try settings.installationID()

        XCTAssertEqual(try settings.installationID(), id)
        XCTAssertEqual(try SecureSettings(keychain: keychain).installationID(), id)
        XCTAssertFalse(try settings.isAppLockEnabled())
        try settings.setAppLockEnabled(true)
        XCTAssertTrue(try settings.isAppLockEnabled())
        try settings.setAppLockEnabled(false)
        XCTAssertFalse(try settings.isAppLockEnabled())
    }
}
