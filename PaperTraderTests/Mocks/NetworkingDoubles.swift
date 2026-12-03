import Foundation
@testable import PaperTrader

/// Records requested delays and returns at once, moving `clock` forward by the same amount.
final class RecordingSleeper: Sleeper {
    private let clock: FixedClock?
    private let recorded = Locked<[Duration]>([])

    init(advancing clock: FixedClock? = nil) {
        self.clock = clock
    }

    var delays: [Duration] { recorded.current }

    func sleep(for duration: Duration) async throws {
        try Task.checkCancellation()
        recorded.withLock { $0.append(duration) }
        clock?.advance(by: duration)
    }
}

struct FixedJitter: JitterSource {
    let value: Double

    func fraction() -> Double { value }
}

final class InMemoryHostStore: PreferredHostStore {
    private let stored: Locked<URL?>

    init(_ host: URL? = nil) {
        stored = Locked(host)
    }

    var saved: URL? { stored.current }

    func load() -> URL? { stored.current }

    func save(_ host: URL) {
        stored.withLock { $0 = host }
    }
}

/// Loads JSON fixtures from the test bundle.
enum Fixture {
    private final class BundleToken {}

    static func data(_ name: String) throws -> Data {
        guard let url = Bundle(for: BundleToken.self).url(forResource: name, withExtension: "json") else {
            throw MockError(name: "missing fixture \(name)")
        }
        return try Data(contentsOf: url)
    }
}
