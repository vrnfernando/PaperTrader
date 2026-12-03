import Foundation
import SwiftData

/// Version 1 of the on-device schema (ADR-011).
///
/// Amounts are stored as `Decimal.description` strings, never as `Double`, and parsed back with
/// the strict `Decimal(apiString:)`. Later versions add a new `VersionedSchema` and a migration
/// stage in `PaperTraderMigrationPlan`; these types never change once shipped.
enum PaperTraderSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [WalletRecord.self, TradeRecord.self, CandleCacheRecord.self, SymbolRulesRecord.self, PortfolioSnapshotRecord.self]
    }

    /// The only wallet. `key` is unique, so a second row can never exist.
    @Model
    final class WalletRecord {
        static let singletonKey = "wallet"

        @Attribute(.unique) var key: String
        var usd: String
        var btc: String
        /// HMAC-SHA256 over the balances, the newest trade and the trade count.
        var seal: Data?
        var updatedAt: Date

        init(usd: String, btc: String, seal: Data?, updatedAt: Date) {
            key = Self.singletonKey
            self.usd = usd
            self.btc = btc
            self.seal = seal
            self.updatedAt = updatedAt
        }
    }

    /// One ledger entry.
    @Model
    final class TradeRecord {
        @Attribute(.unique) var id: UUID
        var clientOrderId: UUID
        /// `OrderSide.rawValue`.
        var side: String
        var price: String
        var btcQuantity: String
        var usdNotional: String
        var fee: String
        var executedAt: Date
        var priceSourceTradeId: Int64
        var usdBalanceAfter: String
        var btcBalanceAfter: String
        /// Insertion order, 1-based. Breaks ties between trades with the same `executedAt`.
        var sequence: Int64

        init(
            id: UUID,
            clientOrderId: UUID,
            side: String,
            price: String,
            btcQuantity: String,
            usdNotional: String,
            fee: String,
            executedAt: Date,
            priceSourceTradeId: Int64,
            usdBalanceAfter: String,
            btcBalanceAfter: String,
            sequence: Int64
        ) {
            self.id = id
            self.clientOrderId = clientOrderId
            self.side = side
            self.price = price
            self.btcQuantity = btcQuantity
            self.usdNotional = usdNotional
            self.fee = fee
            self.executedAt = executedAt
            self.priceSourceTradeId = priceSourceTradeId
            self.usdBalanceAfter = usdBalanceAfter
            self.btcBalanceAfter = btcBalanceAfter
            self.sequence = sequence
        }
    }

    /// The last fetched candles for one interval, newest `capacity` kept, as one JSON payload.
    @Model
    final class CandleCacheRecord {
        /// `CandleInterval.rawValue`.
        @Attribute(.unique) var interval: String
        @Attribute(.externalStorage) var payload: Data
        var count: Int
        var updatedAt: Date

        init(interval: String, payload: Data, count: Int, updatedAt: Date) {
            self.interval = interval
            self.payload = payload
            self.count = count
            self.updatedAt = updatedAt
        }
    }

    /// The last fetched exchange rules for a symbol.
    @Model
    final class SymbolRulesRecord {
        @Attribute(.unique) var symbol: String
        var tickSize: String
        var minQuantity: String
        var maxQuantity: String
        var stepSize: String
        var minNotional: String
        var maxNotional: String?
        var updatedAt: Date

        init(
            symbol: String,
            tickSize: String,
            minQuantity: String,
            maxQuantity: String,
            stepSize: String,
            minNotional: String,
            maxNotional: String?,
            updatedAt: Date
        ) {
            self.symbol = symbol
            self.tickSize = tickSize
            self.minQuantity = minQuantity
            self.maxQuantity = maxQuantity
            self.stepSize = stepSize
            self.minNotional = minNotional
            self.maxNotional = maxNotional
            self.updatedAt = updatedAt
        }
    }

    /// The latest valuation, for the offline "last known" portfolio. A single row.
    @Model
    final class PortfolioSnapshotRecord {
        static let singletonKey = "latest"

        @Attribute(.unique) var key: String
        var usd: String
        var btc: String
        var price: String
        var takenAt: Date

        init(usd: String, btc: String, price: String, takenAt: Date) {
            key = Self.singletonKey
            self.usd = usd
            self.btc = btc
            self.price = price
            self.takenAt = takenAt
        }
    }
}

typealias WalletRecord = PaperTraderSchemaV1.WalletRecord
typealias TradeRecord = PaperTraderSchemaV1.TradeRecord
typealias CandleCacheRecord = PaperTraderSchemaV1.CandleCacheRecord
typealias SymbolRulesRecord = PaperTraderSchemaV1.SymbolRulesRecord
typealias PortfolioSnapshotRecord = PaperTraderSchemaV1.PortfolioSnapshotRecord

/// Migrations between schema versions. Only V1 exists, so there are no stages yet.
enum PaperTraderMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [PaperTraderSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

/// Builds the app's `ModelContainer`.
enum PersistenceStack {
    /// `inMemory` containers are private to the caller: each gets a unique name.
    static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        inMemory ? try make(ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true))
            : try makeContainer(named: "PaperTrader")
    }

    /// An on-disk store. The Mock environment uses its own name so it never touches live data.
    static func makeContainer(named name: String) throws -> ModelContainer {
        try make(ModelConfiguration(name, schema: schema))
    }

    private static var schema: Schema { Schema(versionedSchema: PaperTraderSchemaV1.self) }

    private static func make(_ configuration: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(for: schema, migrationPlan: PaperTraderMigrationPlan.self, configurations: configuration)
    }
}
