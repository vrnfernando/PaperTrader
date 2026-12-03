import Foundation

/// One frame from a combined-stream connection.
///
/// Market events arrive wrapped as `{"stream": …, "data": {…}}`. Replies to `SUBSCRIBE` carry an
/// `id`, and `serverShutdown` may come wrapped or bare.
enum BinanceStreamMessage: Decodable, Hashable, Sendable {
    case trade(TradeEventDTO)
    case kline(KlineEventDTO)
    case miniTicker(MiniTickerEventDTO)
    case serverShutdown
    /// A reply to a subscription request, or an error reply with the same `id`.
    case reply(id: Int)
    /// An event type the client does not use.
    case ignored(eventType: String)

    private enum EnvelopeKeys: String, CodingKey {
        case data
        case id
    }

    private enum EventKeys: String, CodingKey {
        case eventType = "e"
    }

    init(from decoder: any Decoder) throws {
        let envelope = try decoder.container(keyedBy: EnvelopeKeys.self)
        if envelope.contains(.data) {
            self = try Self.event(from: envelope.superDecoder(forKey: .data))
        } else if let id = try envelope.decodeIfPresent(Int.self, forKey: .id) {
            self = .reply(id: id)
        } else {
            self = try Self.event(from: decoder)
        }
    }

    private static func event(from decoder: any Decoder) throws -> BinanceStreamMessage {
        let type = try decoder.container(keyedBy: EventKeys.self).decode(String.self, forKey: .eventType)
        switch type {
        case "trade": return .trade(try TradeEventDTO(from: decoder))
        case "kline": return .kline(try KlineEventDTO(from: decoder))
        case "24hrMiniTicker": return .miniTicker(try MiniTickerEventDTO(from: decoder))
        case "serverShutdown": return .serverShutdown
        default: return .ignored(eventType: type)
        }
    }
}

/// `<symbol>@trade`.
struct TradeEventDTO: Decodable, Hashable, Sendable {
    let eventTime: Int64
    let tradeId: Int64
    let price: String
    let quantity: String
    let tradeTime: Int64

    private enum CodingKeys: String, CodingKey {
        case eventTime = "E"
        case tradeId = "t"
        case price = "p"
        case quantity = "q"
        case tradeTime = "T"
    }
}

/// `<symbol>@kline_<interval>`.
struct KlineEventDTO: Decodable, Hashable, Sendable {
    struct Kline: Decodable, Hashable, Sendable {
        let openTime: Int64
        let closeTime: Int64
        let interval: String
        let open: String
        let close: String
        let high: String
        let low: String
        let volume: String
        let isClosed: Bool

        private enum CodingKeys: String, CodingKey {
            case openTime = "t"
            case closeTime = "T"
            case interval = "i"
            case open = "o"
            case close = "c"
            case high = "h"
            case low = "l"
            case volume = "v"
            case isClosed = "x"
        }
    }

    let eventTime: Int64
    let kline: Kline

    private enum CodingKeys: String, CodingKey {
        case eventTime = "E"
        case kline = "k"
    }
}

/// `<symbol>@miniTicker`: rolling 24-hour window, pushed every second.
struct MiniTickerEventDTO: Decodable, Hashable, Sendable {
    let eventTime: Int64
    let close: String
    let open: String
    let high: String
    let low: String
    let volume: String

    private enum CodingKeys: String, CodingKey {
        case eventTime = "E"
        case close = "c"
        case open = "o"
        case high = "h"
        case low = "l"
        case volume = "v"
    }
}
