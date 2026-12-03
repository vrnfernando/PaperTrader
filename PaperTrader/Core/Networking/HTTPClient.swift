import Foundation
import OSLog

protocol HTTPClient: Sendable {
    /// Sends `endpoint` and decodes the body.
    /// Throws `NetworkError`, or `CancellationError` when the calling task is cancelled.
    func send<Response: Decodable & Sendable>(_ endpoint: Endpoint, as type: Response.Type) async throws -> Response
}

/// `URLSession`-based client with host failover, retries and rate-limit pacing.
///
/// - 451, DNS and connect failures move to the next host without using up a retry.
/// - 429, 5xx, timeouts and dropped connections retry up to `RetryPolicy.maxAttempts` times.
/// - 418 starts a ban during which no request reaches the network.
/// - Being offline fails at once.
final class URLSessionHTTPClient: HTTPClient {
    private let session: URLSession
    private let failover: HostFailover
    private let rateLimiter: RateLimiter
    private let retryPolicy: RetryPolicy
    private let sleeper: any Sleeper
    private let jitter: any JitterSource
    private let clock: any Clock

    init(
        session: URLSession,
        failover: HostFailover,
        rateLimiter: RateLimiter,
        retryPolicy: RetryPolicy = .standard,
        sleeper: any Sleeper,
        jitter: any JitterSource,
        clock: any Clock
    ) {
        self.session = session
        self.failover = failover
        self.rateLimiter = rateLimiter
        self.retryPolicy = retryPolicy
        self.sleeper = sleeper
        self.jitter = jitter
        self.clock = clock
    }

    /// A session for market data: no HTTP cache, short timeouts, fail fast when offline.
    static func makeSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 30
        configuration.waitsForConnectivity = false
        configuration.httpAdditionalHeaders = ["Accept": "application/json"]
        if let protocolClasses {
            configuration.protocolClasses = protocolClasses
        }
        return URLSession(configuration: configuration)
    }

    func send<Response: Decodable & Sendable>(_ endpoint: Endpoint, as _: Response.Type) async throws -> Response {
        let data = try await data(for: endpoint)
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            let reason = String(describing: error)
            Log.networking.error("Decoding \(endpoint.path, privacy: .public) failed: \(reason, privacy: .public)")
            throw NetworkError.decoding
        }
    }

    private func data(for endpoint: Endpoint) async throws -> Data {
        var attempt = 1
        var triedHosts = Set<URL>()
        var hostError = NetworkError.unreachable

        while true {
            try Task.checkCancellation()
            try await rateLimiter.permit(weight: endpoint.weight)
            guard let host = await failover.host(excluding: triedHosts) else { throw hostError }
            guard let url = endpoint.url(on: host) else { throw NetworkError.invalidRequest }

            switch try await perform(URLRequest(url: url)) {
            case .success(let data):
                await failover.markWorking(host)
                return data
            case .nextHost(let error):
                Log.networking.notice("Host \(host.host() ?? "?", privacy: .public) failed; trying the next one")
                triedHosts.insert(host)
                hostError = error
            case .retry(let error, let usesBackoff):
                guard attempt < retryPolicy.maxAttempts else { throw error }
                if usesBackoff {
                    try await sleeper.sleep(for: retryPolicy.backoff.delay(forAttempt: attempt, jitter: jitter))
                }
                attempt += 1
            case .fail(let error):
                throw error
            }
        }
    }

    private enum Outcome {
        case success(Data)
        case nextHost(NetworkError)
        /// Retry, after an exponential backoff unless the rate limiter already holds the next call.
        case retry(NetworkError, usesBackoff: Bool)
        case fail(NetworkError)
    }

    private func perform(_ request: URLRequest) async throws -> Outcome {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            return try outcome(for: error)
        }
        guard let http = response as? HTTPURLResponse else { return .fail(.http(statusCode: 0)) }
        return await outcome(for: http, data: data)
    }

    private func outcome(for error: URLError) throws -> Outcome {
        switch error.code {
        case .cancelled:
            throw CancellationError()
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
            return .fail(.offline)
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed:
            return .nextHost(.unreachable)
        case .timedOut:
            return .retry(.timeout, usesBackoff: true)
        case .networkConnectionLost:
            return .retry(.unreachable, usesBackoff: true)
        default:
            return .fail(.unreachable)
        }
    }

    private func outcome(for response: HTTPURLResponse, data: Data) async -> Outcome {
        let retryAfter = RetryPolicy.retryAfter(response.value(forHTTPHeaderField: "Retry-After"), now: clock.now)
        if let usedWeight = response.value(forHTTPHeaderField: "X-MBX-USED-WEIGHT-1M").flatMap(Int.init) {
            await rateLimiter.recordUsedWeight(usedWeight)
        }

        switch response.statusCode {
        case 200..<300:
            return .success(data)
        case 429:
            Log.networking.warning("Rate limited; retry after \(String(describing: retryAfter), privacy: .public)")
            await rateLimiter.recordRateLimited(retryAfter: retryAfter)
            return .retry(.rateLimited(retryAfter: retryAfter), usesBackoff: false)
        case 418:
            let until = await rateLimiter.recordBan(retryAfter: retryAfter)
            Log.networking.error("IP banned until \(until, privacy: .public)")
            return .fail(.banned(until: until))
        case 451:
            return .nextHost(.regionRestricted)
        case 500..<600:
            return .retry(.http(statusCode: response.statusCode), usesBackoff: true)
        default:
            return .fail(.http(statusCode: response.statusCode))
        }
    }
}
