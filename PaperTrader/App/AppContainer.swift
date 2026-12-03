import Foundation
import OSLog

/// Composition root. The only place where concrete implementations are chosen and wired.
///
/// Dependencies are created here and passed down through initializers; nothing else in the
/// app reaches for shared instances. Later phases add repositories, use cases and view-model
/// factories, each selected by `configuration.environment`.
@MainActor
final class AppContainer {
    let configuration: LaunchConfiguration

    init(configuration: LaunchConfiguration) {
        self.configuration = configuration
        Log.app.info(
            "Container ready: env=\(configuration.environment.rawValue, privacy: .public) uiTest=\(configuration.isUITestMode)"
        )
    }
}
