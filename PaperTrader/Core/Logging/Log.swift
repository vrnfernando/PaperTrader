import Foundation
import OSLog

/// `os.Logger` categories. Add a category here when a new subsystem starts logging.
enum Log {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.nextventures.PaperTrader"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let networking = Logger(subsystem: subsystem, category: "networking")
    static let stream = Logger(subsystem: subsystem, category: "stream")
    static let persistence = Logger(subsystem: subsystem, category: "persistence")
}
