import Foundation

/// A distinguishable error for test doubles to throw.
struct MockError: Error, Equatable, Sendable {
    let name: String

    static let notConfigured = MockError(name: "notConfigured")
}
