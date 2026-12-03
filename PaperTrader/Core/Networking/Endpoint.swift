import Foundation

/// A GET request relative to whichever host is active.
struct Endpoint: Hashable, Sendable {
    let path: String
    let queryItems: [URLQueryItem]
    /// The request weight the server charges, used to pace calls before the limit is reached.
    let weight: Int

    init(path: String, queryItems: [URLQueryItem] = [], weight: Int = 1) {
        self.path = path
        self.queryItems = queryItems
        self.weight = weight
    }

    func url(on host: URL) -> URL? {
        guard var components = URLComponents(url: host, resolvingAgainstBaseURL: false) else { return nil }
        components.path = path
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url
    }
}
