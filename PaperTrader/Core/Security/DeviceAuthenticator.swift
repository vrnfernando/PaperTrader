import Foundation
import LocalAuthentication
import OSLog

/// What the device can use to confirm its owner.
enum DeviceAuthAvailability: Hashable, Sendable {
    case faceID
    case touchID
    case opticID
    /// No biometrics enrolled, but a passcode is set.
    case passcodeOnly
    /// No passcode is set, so the app cannot be locked.
    case unavailable
}

/// Confirms the device owner (Face ID / Touch ID / Optic ID, falling back to the passcode).
protocol DeviceAuthenticating: Sendable {
    func availability() -> DeviceAuthAvailability
    /// `true` when the owner was confirmed; `false` when they cancelled or failed.
    func authenticate(reason: String) async -> Bool
}

/// `DeviceAuthenticating` over `LocalAuthentication`. A new `LAContext` is used per request so a
/// previous success is never reused.
struct LocalDeviceAuthenticator: DeviceAuthenticating {
    func availability() -> DeviceAuthAvailability {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return .unavailable }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        case .none: return .passcodeOnly
        @unknown default: return .passcodeOnly
        }
    }

    func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            Log.app.notice("Device authentication did not succeed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
