import XCTest
@testable import PaperTrader

final class LaunchConfigurationTests: XCTestCase {
    func testReadsLiveEnvironmentFromInfoPlist() {
        let config = LaunchConfiguration.resolve(
            infoDictionary: ["AppEnvironment": "live"],
            arguments: [],
            processEnvironment: [:]
        )

        XCTAssertEqual(config.environment, .live)
        XCTAssertFalse(config.isUITestMode)
        XCTAssertFalse(config.shouldResetState)
        XCTAssertFalse(config.isHostingUnitTests)
    }

    func testReadsMockEnvironmentFromInfoPlist() {
        let config = LaunchConfiguration.resolve(
            infoDictionary: ["AppEnvironment": "mock"],
            arguments: [],
            processEnvironment: [:]
        )

        XCTAssertEqual(config.environment, .mock)
    }

    func testMissingOrUnknownEnvironmentFallsBackToLive() {
        let missing = LaunchConfiguration.resolve(infoDictionary: nil, arguments: [], processEnvironment: [:])
        let unknown = LaunchConfiguration.resolve(
            infoDictionary: ["AppEnvironment": "staging"],
            arguments: [],
            processEnvironment: [:]
        )

        XCTAssertEqual(missing.environment, .live)
        XCTAssertEqual(unknown.environment, .live)
    }

    func testUITestModeForcesMockEnvironment() {
        let config = LaunchConfiguration.resolve(
            infoDictionary: ["AppEnvironment": "live"],
            arguments: ["PaperTrader", "-UITestMode", "-ResetState"],
            processEnvironment: [:]
        )

        XCTAssertEqual(config.environment, .mock)
        XCTAssertTrue(config.isUITestMode)
        XCTAssertTrue(config.shouldResetState)
    }

    func testDetectsUnitTestHost() {
        let config = LaunchConfiguration.resolve(
            infoDictionary: nil,
            arguments: [],
            processEnvironment: ["XCTestConfigurationFilePath": "/tmp/config.xctestconfiguration"]
        )

        XCTAssertTrue(config.isHostingUnitTests)
    }

    func testBundledInfoPlistDeclaresAKnownEnvironment() throws {
        let raw = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "AppEnvironment") as? String)

        XCTAssertNotNil(AppEnvironment(rawValue: raw), "Unexpected APP_ENV value: \(raw)")
    }

    func testSimulationsApplyOnlyToTheMockEnvironment() {
        let arguments = ["-SimulateOffline", "-SimulateRateLimit", "-SomethingElse"]
        let mock = LaunchConfiguration.resolve(
            infoDictionary: ["AppEnvironment": "mock"],
            arguments: arguments,
            processEnvironment: [:]
        )
        let live = LaunchConfiguration.resolve(
            infoDictionary: ["AppEnvironment": "live"],
            arguments: arguments,
            processEnvironment: [:]
        )

        XCTAssertEqual(mock.simulations, [.offline, .rateLimited])
        XCTAssertTrue(live.simulations.isEmpty)
    }
}
