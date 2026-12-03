import Foundation

/// Intercepts every request of a session configured with it and answers from a handler.
/// No request leaves the process. Tests run serially, so one global handler is enough.
final class URLProtocolStub: URLProtocol {
    enum Reply: Sendable {
        case response(status: Int, headers: [String: String] = [:], body: Data = Data())
        case failure(URLError.Code)
        /// Never answers; the request ends only when it is cancelled.
        case hang
    }

    typealias Handler = @Sendable (URLRequest) -> Reply

    private struct Registry: Sendable {
        var handler: Handler?
        var requests: [URLRequest] = []
    }

    private static let registry = Locked(Registry())

    static func install(_ handler: @escaping Handler) {
        registry.withLock { $0 = Registry(handler: handler) }
    }

    /// Answers with `replies` in order, repeating the last one.
    static func install(sequence replies: [Reply]) {
        let index = Locked(0)
        install { _ in
            let position = index.withLock { position in
                defer { position += 1 }
                return position
            }
            return replies[min(position, replies.count - 1)]
        }
    }

    static func reset() {
        registry.withLock { $0 = Registry() }
    }

    static var requests: [URLRequest] { registry.current.requests }

    override static func canInit(with _: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let handler = Self.registry.withLock {
            $0.requests.append(request)
            return $0.handler
        }
        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        switch handler(request) {
        case let .response(status, headers, body):
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .hang:
            break
        }
    }

    override func stopLoading() {}
}
