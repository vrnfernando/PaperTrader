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
    /// Debug-only launch arguments that make the Mock environment misbehave on purpose, to demo
    /// and test the resilience paths. Ignored in Release builds and in the live environment.
    enum Simulation: String, Sendable, CaseIterable {
        /// The stream reports offline and sends nothing.
        case offline = "-SimulateOffline"
        /// The stream stays connected but sends no ticks, so the price goes stale.
        case stalePrice = "-SimulateStalePrice"
        /// REST answers 429 Too Many Requests.
        case rateLimited = "-SimulateRateLimit"
        /// REST answers 451 (region restricted).
        case geoBlocked = "-SimulateGeoBlock"
    }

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
    /// Active simulations; always empty outside the Mock environment and in Release builds.
    var simulations: Set<Simulation> = []

    static func resolve(
        infoDictionary: [String: Any]?,
        arguments: [String],
        processEnvironment: [String: String]
    ) -> LaunchConfiguration {
        let isUITestMode = arguments.contains(Argument.uiTestMode)
        let configured = (infoDictionary?[Key.infoPlistEnvironment] as? String)
            .flatMap(AppEnvironment.init(rawValue:))
        let environment = isUITestMode ? .mock : (configured ?? .live)
        return LaunchConfiguration(
            environment: environment,
            isUITestMode: isUITestMode,
            shouldResetState: arguments.contains(Argument.resetState),
            isHostingUnitTests: processEnvironment[Key.xcTestConfiguration] != nil,
            simulations: environment == .mock ? simulations(in: arguments) : []
        )
    }

    private static func simulations(in arguments: [String]) -> Set<Simulation> {
        #if DEBUG
        Set(Simulation.allCases.filter { arguments.contains($0.rawValue) })
        #else
        []
        #endif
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
