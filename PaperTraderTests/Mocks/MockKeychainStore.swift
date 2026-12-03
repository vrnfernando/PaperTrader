import Foundation
@testable import PaperTrader

/// An in-memory Keychain. Set `error` to make every call fail, e.g. `.interactionNotAllowed`.
final class MockKeychainStore: KeychainStore {
    private struct State {
        var items: [String: Data] = [:]
        var error: KeychainError?
        var writes = 0
    }

    private let state = Locked(State())

    var items: [String: Data] { state.current.items }
    var writeCount: Int { state.current.writes }

    func fail(with error: KeychainError?) {
        state.withLock { $0.error = error }
    }

    func data(forKey key: String) throws(KeychainError) -> Data? {
        let current = state.current
        if let error = current.error { throw error }
        return current.items[key]
    }

    func set(_ data: Data, forKey key: String) throws(KeychainError) {
        let error = state.withLock { state -> KeychainError? in
            if let error = state.error { return error }
            state.items[key] = data
            state.writes += 1
            return nil
        }
        if let error { throw error }
    }

    func removeValue(forKey key: String) throws(KeychainError) {
        let error = state.withLock { state -> KeychainError? in
            if let error = state.error { return error }
            state.items[key] = nil
            return nil
        }
        if let error { throw error }
    }
}
