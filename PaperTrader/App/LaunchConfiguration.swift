import Foundation

/// The data source the app runs against.
enum AppEnvironment: String, Sendable, CaseIterable {
    /// Live Binance REST and WebSocket market data.
    case live
    /// Bundled fixtures and a replayed, deterministic market stream. No network.
    case mock
}

/// Everything decided at launch: which environment to use and which test hooks are active.
///
/// Resolved from the `AppEnvironment` Info.plist key (set per build configuration through
/// `APP_ENV` in `Config/*.xcconfig`) and the process launch arguments.
struct LaunchConfiguration: Sendable, Equatable {
    enum Argument {
        static let uiTestMode = "-UITestMode"
        static let resetState = "-ResetState"
    }

    enum Key {
        static let infoPlistEnvironment = "AppEnvironment"
        static let xcTestConfiguration = "XCTestConfigurationFilePath"
    }

    let environment: AppEnvironment
    /// Launched by XCUITest. Forces the mock environment so UI tests never touch the network.
    let isUITestMode: Bool
    /// Wipe all persisted state before the first screen appears.
    let shouldResetState: Bool
    /// Hosting the unit-test bundle. The app shows an inert scene and starts no work.
    let isHostingUnitTests: Bool

    static func resolve(
        infoDictionary: [String: Any]?,
        arguments: [String],
        processEnvironment: [String: String]
    ) -> LaunchConfiguration {
        let isUITestMode = arguments.contains(Argument.uiTestMode)
        let configured = (infoDictionary?[Key.infoPlistEnvironment] as? String)
            .flatMap(AppEnvironment.init(rawValue:))
        return LaunchConfiguration(
            environment: isUITestMode ? .mock : (configured ?? .live),
            isUITestMode: isUITestMode,
            shouldResetState: arguments.contains(Argument.resetState),
            isHostingUnitTests: processEnvironment[Key.xcTestConfiguration] != nil
        )
    }

    static var current: LaunchConfiguration {
        let processInfo = ProcessInfo.processInfo
        return resolve(
            infoDictionary: Bundle.main.infoDictionary,
            arguments: processInfo.arguments,
            processEnvironment: processInfo.environment
        )
    }
}
