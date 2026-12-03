import Foundation
import OSLog

/// Remote market data. Methods throw `MarketDataError`, or `CancellationError` when cancelled.
protocol MarketDataRemoteSource: Sendable {
    /// Up to `limit` candles, oldest first; from `startTime` onwards when given (backfill).
    func candles(interval: CandleInterval, limit: Int, startTime: Date?) async throws -> [Candle]
    func stats24h() async throws -> MarketStats
    func latestPrice() async throws -> Price
    func symbolRules() async throws -> SymbolRules
}

/// `MarketDataRemoteSource` over the Binance public REST API.
struct BinanceRESTDataSource: MarketDataRemoteSource {
    private let client: any HTTPClient
    private let clock: any Clock
    private let symbol: String

    init(client: any HTTPClient, clock: any Clock, symbol: String = BinanceEndpoints.symbol) {
        self.client = client
        self.clock = clock
        self.symbol = symbol
    }

    func candles(interval: CandleInterval, limit: Int, startTime: Date?) async throws -> [Candle] {
        let endpoint = BinanceEndpoints.klines(symbol: symbol, interval: interval, limit: limit, startTime: startTime)
        let dtos = try await request(endpoint, as: [KlineDTO].self)
        let now = clock.now
        return try mapped { try dtos.map { try BinanceMapper.candle($0, interval: interval, now: now) } }
    }

    func stats24h() async throws -> MarketStats {
        let dto = try await request(BinanceEndpoints.ticker24h(symbol: symbol), as: Ticker24hDTO.self)
        return try mapped { try BinanceMapper.stats(dto) }
    }

    func latestPrice() async throws -> Price {
        let dto = try await request(BinanceEndpoints.tickerPrice(symbol: symbol), as: TickerPriceDTO.self)
        return try mapped { try BinanceMapper.price(dto) }
    }

    func symbolRules() async throws -> SymbolRules {
        let dto = try await request(BinanceEndpoints.exchangeInfo(symbol: symbol), as: ExchangeInfoDTO.self)
        return try mapped { try BinanceMapper.rules(dto, symbol: symbol) }
    }

    private func request<Response: Decodable & Sendable>(_ endpoint: Endpoint, as type: Response.Type) async throws -> Response {
        do {
            return try await client.send(endpoint, as: type)
        } catch let error as NetworkError {
            throw MarketDataError(error)
        }
    }

    /// Runs a mapper, turning an invalid field into `MarketDataError.invalidResponse`.
    private func mapped<Value>(_ body: () throws -> Value) throws -> Value {
        do {
            return try body()
        } catch let error as MappingError {
            Log.networking.error("Invalid \(error.field, privacy: .public) in Binance response")
            throw MarketDataError.invalidResponse
        }
    }
}

extension MarketDataError {
    init(_ error: NetworkError) {
        switch error {
        case .offline: self = .offline
        case .timeout: self = .timeout
        case .unreachable: self = .unreachable
        case .rateLimited(let retryAfter): self = .rateLimited(retryAfter: retryAfter)
        case .banned(let until): self = .ipBanned(until: until)
        case .regionRestricted: self = .regionRestricted
        case .http(let statusCode): self = .server(statusCode: statusCode)
        case .decoding, .invalidRequest: self = .invalidResponse
        }
    }
}
