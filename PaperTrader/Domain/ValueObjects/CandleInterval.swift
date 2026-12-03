import Foundation

/// Chart intervals offered in the UI. Raw values are Binance's case-sensitive interval codes.
enum CandleInterval: String, Hashable, Sendable, CaseIterable {
    case oneMinute = "1m"
    case fiveMinutes = "5m"
    case fifteenMinutes = "15m"
    case oneHour = "1h"
    case fourHours = "4h"
    case oneDay = "1d"

    var duration: Duration {
        switch self {
        case .oneMinute: .seconds(60)
        case .fiveMinutes: .seconds(5 * 60)
        case .fifteenMinutes: .seconds(15 * 60)
        case .oneHour: .seconds(60 * 60)
        case .fourHours: .seconds(4 * 60 * 60)
        case .oneDay: .seconds(24 * 60 * 60)
        }
    }
}
