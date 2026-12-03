import XCTest
@testable import PaperTrader

@MainActor
final class AppContainerTests: XCTestCase {
    func testContainerResolvesWithMockConfiguration() {
        let configuration = LaunchConfiguration.resolve(
            infoDictionary: ["AppEnvironment": "mock"],
            arguments: [],
            processEnvironment: [:]
        )

        let container = AppContainer(configuration: configuration)

        XCTAssertEqual(container.configuration, configuration)
        XCTAssertEqual(container.configuration.environment, .mock)
    }

    func testContainerResolvesFromCurrentProcess() {
        let container = AppContainer(configuration: .current)

        XCTAssertTrue(container.configuration.isHostingUnitTests)
    }
}
