import Foundation

/// Remembers the last host that worked, across launches.
protocol PreferredHostStore: Sendable {
    func load() -> URL?
    func save(_ host: URL)
}

struct UserDefaultsHostStore: PreferredHostStore {
    let key: String

    func load() -> URL? {
        UserDefaults.standard.url(forKey: key)
    }

    func save(_ host: URL) {
        UserDefaults.standard.set(host, forKey: key)
    }
}

/// Chooses which host to call. Starts from the remembered working host, moves down the list when
/// a host is region-blocked or unreachable, and remembers the one that answers.
actor HostFailover {
    private let hosts: [URL]
    private let store: any PreferredHostStore
    private var currentIndex: Int

    /// `hosts` is the priority order. Must not be empty.
    init(hosts: [URL], store: any PreferredHostStore) {
        precondition(!hosts.isEmpty, "HostFailover needs at least one host")
        self.hosts = hosts
        self.store = store
        currentIndex = store.load().flatMap { hosts.firstIndex(of: $0) } ?? 0
    }

    var current: URL { hosts[currentIndex] }

    /// The current host if it has not been tried for this request, else the next untried host in
    /// priority order (wrapping around). `nil` once every host has been tried.
    func host(excluding tried: Set<URL>) -> URL? {
        (0..<hosts.count)
            .map { hosts[(currentIndex + $0) % hosts.count] }
            .first { !tried.contains($0) }
    }

    func markWorking(_ host: URL) {
        guard let index = hosts.firstIndex(of: host), index != currentIndex else { return }
        currentIndex = index
        store.save(host)
    }
}
