import SwiftUI
import UIKit

@main
struct PaperTraderApp: App {
    @State private var container = AppContainer(configuration: .current)
    @AppStorage(AppearancePreference.storageKey) private var appearance = AppearancePreference.dark

    init() {
        // UI tests don't wait for transitions; the app settles between steps.
        if LaunchConfiguration.current.isUITestMode { UIView.setAnimationsEnabled(false) }
    }

    var body: some Scene {
        WindowGroup {
            if container.configuration.isHostingUnitTests {
                // Unit tests use this process only as a host; start no networking or persistence.
                Color.clear
            } else {
                RootView(container: container)
                    .preferredColorScheme(appearance.colorScheme)
                    .environment(\.allowsDecorativeMotion, !container.configuration.isUITestMode)
            }
        }
    }
}
