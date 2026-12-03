import SwiftUI

@main
struct PaperTraderApp: App {
    @State private var container = AppContainer(configuration: .current)

    var body: some Scene {
        WindowGroup {
            if container.configuration.isHostingUnitTests {
                // Unit tests use this process only as a host; start no networking or persistence.
                Color.clear
            } else {
                RootView(container: container)
                    .preferredColorScheme(.dark)
            }
        }
    }
}
