# Architecture

PaperTrader is a SwiftUI paper-trading simulator for the BTC/USD spot market. Market data is live
(Binance public REST + WebSocket); trading is fully local. See [DECISIONS.md](DECISIONS.md) for the
reasoning behind each choice.

## Layers

```mermaid
flowchart TB
    subgraph Presentation
        V[SwiftUI Views] --> VM["@MainActor @Observable ViewModels"]
    end
    subgraph Domain["Domain (Foundation only)"]
        UC[Use Cases] --> RP[Repository protocols]
        E[Entities and Value Objects]
    end
    subgraph Data
        RI[Repository implementations] --> REST[REST client]
        RI --> WS[WebSocket stream client]
        RI --> SD[(SwiftData)]
        RI --> KC[(Keychain)]
    end
    VM --> UC
    RI -. implements .-> RP
    App[AppContainer: composition root] --> VM
    App --> RI
```

Dependency rule: Presentation → Domain ← Data. Domain imports nothing but Foundation. View models
call use cases only. `AppContainer` is the only place that names concrete types.

## Data flow

```mermaid
flowchart LR
    REST[Binance REST] --> RC[REST client] --> MR[MarketDataRepository] --> LC[LoadChart / BackfillChart] --> CH[Chart]
    MR <--> CACHE[(SwiftData candle cache)]
    WS[Binance WebSocket] --> SC[BinanceStreamClient actor]
    SC -->|ticks, throttled to ~8 Hz| PRICE[Price + stats]
    SC -->|kline updates| CH
    SC -->|latest trade price| ENG[TradingEngine actor]
    TS[Trade sheet] --> EX[ExecuteMarketOrder] --> ENG
    ENG -->|one transaction + HMAC seal| PS[(SwiftData ledger + wallet)]
    PS -->|changes| PF[Portfolio / History]
```

- **History:** REST candles feed the chart and are cached per interval. After a reconnect,
  `BackfillChartUseCase` fetches from the last `openTime` and merges by `openTime`.
- **Live:** the stream fans out ticks, klines and 24-hour stats to each subscriber. View models
  coalesce ticks for display; the engine keeps the latest one at full rate.
- **Trades:** the engine fills at the quote locked on review, writes the trade, wallet and new seal
  in one transaction, and the portfolio and history refresh from the repository's change stream.

## Concurrency model

- Swift 6 language mode, strict concurrency `complete`, no default actor isolation (ADR-002).
- View models and `AppContainer` are `@MainActor`.
- The trading engine, the market stream client and SwiftData stores (`@ModelActor`) are actors.
- Streams are exposed as `AsyncStream`; SwiftUI consumes them in `.task {}` so they are cancelled
  with the view.

## Domain at a glance

| Type | Role |
|---|---|
| `Money`, `BTCAmount`, `Price` | `Decimal` value types; units cannot be mixed by accident (ADR-006) |
| `OrderPlanner` | Pure validation chain and order maths → `ExecutionPlan` (ADR-008) |
| `CostBasis` | Average-cost basis and realized P&L, replayed from the ledger |
| `CandleSeries` | Candles merged by `openTime`, sorted, capped at 1,000 |
| `Portfolio` | Valuation (live / last-known / unavailable), total value and P&L |
| Use cases | `ExecuteMarketOrder`, `ObservePortfolio`, `LoadChart`, `BackfillChart`, `ResetAccount` |

## Networking (REST)

```mermaid
flowchart LR
    DS[BinanceRESTDataSource] -->|Endpoint| C[URLSessionHTTPClient]
    C --> RL[RateLimiter: weight, 429 hold, 418 ban]
    C --> HF[HostFailover: 451 / connect errors]
    C --> RP[RetryPolicy: 5xx, timeouts, 3 attempts]
    C --> S[(URLSession)]
    DS -->|DTO → Mapper| D[Candle / MarketStats / Price / SymbolRules]
```

Transport errors are `NetworkError` (Core); the data source maps them to `MarketDataError`
(Domain), which carries the user-facing message (ADR-009).

## Environments

| Scheme | Configuration | `APP_ENV` | Data source |
|---|---|---|---|
| `PaperTrader` | Debug | `live` | Binance REST + WebSocket |
| `PaperTrader-Mock` | Mock | `mock` | Bundled fixtures + replayed stream |
| (archive) | Release | `live` | Binance REST + WebSocket |

`-UITestMode` forces `mock`; `-ResetState` wipes persisted state on launch (ADR-003). In the Mock
environment (DEBUG builds) `-SimulateOffline`, `-SimulateStalePrice`, `-SimulateRateLimit` and
`-SimulateGeoBlock` exercise the failure paths (ADR-014).

## Source layout

Folders are created in the phase that adds their first file (ADR-005).

```
PaperTrader/
├── App/                      # @main, AppContainer, LaunchConfiguration, scenePhase handling
├── Core/
│   ├── Extensions/
│   ├── Formatting/           # Formatters (USD, BTC, percent, spoken), AmountParser
│   ├── Logging/              # os.Logger categories
│   ├── Networking/           # HTTPClient, Endpoint, RetryPolicy, RateLimiter, HostFailover
│   ├── WebSocket/            # WebSocketClient protocol + URLSession impl, ReconnectPolicy
│   ├── Connectivity/         # NWPathMonitor wrapper → AsyncStream<NetworkStatus>
│   ├── Concurrency/          # Broadcaster / KeyedBroadcaster (multi-subscriber AsyncStream fan-out)
│   └── Security/             # KeychainStore protocol + impl
├── Domain/
│   ├── Entities/  ValueObjects/  Errors/  Repositories/  UseCases/
│   └── Services/             # Clock, TradingConfig, OrderPlanner, TradingEngine (actor), CostBasis, CandleSeries, OrderSizing, LedgerReplay
├── Data/
│   ├── Remote/REST/  Remote/Stream/   # Stream: BinanceStreamClient actor, event DTOs, sequencer
│   ├── Local/SwiftData/      # Schema V1, migration plan, PortfolioStore / MarketCacheStore (@ModelActor)
│   ├── Local/Keychain/       # HMACLedgerSigner, SecureSettings
│   ├── Repositories/         # SwiftDataPortfolioRepository, BinanceMarketDataRepository
│   └── Mock/                 # SyntheticMarket, ReplayMarketStream, MockMarketDataSource
├── Features/                 # Root (TabView, PreviewData), Market (+ DGCharts chart), Trade, Portfolio, History, Settings
├── DesignSystem/             # Theme, GlassCard/glassContainer, button styles, PriceFlash, status pill, toast
└── Resources/                # Assets, Localizable.xcstrings, bundled exchangeInfo fallback
Config/                       # xcconfigs per configuration + Info.plist additions
PaperTraderTests/             # Domain/ Data/ Features/ Core/ App/ Mocks/ Fixtures/
PaperTraderUITests/
```

## UI layer

Each screen is a `View` plus a `@MainActor @Observable` ViewModel owned as `@State`, with one
state enum and a `run()` started from `.task {}` (ADR-013). `RootView` is a `TabView` (Market,
Portfolio, History, Settings); Trade opens as a sheet from Market. The chart is a DGCharts
`CombinedChartView` (candles + volume) updated incrementally, with its price axis fitted to the
candles in view (ADR-016). Price ticks are coalesced and published on a display timer; Buy/Sell need a connected stream and a fresh quote.

`AppViewModel` sits above the tabs and owns launch, background/foreground, app lock and ledger
recovery (ADR-014):

```mermaid
stateDiagram-v2
    [*] --> Active: launch (seed, verify seal, start stream)
    Active --> Background: stop stream, lock if enabled
    Background --> Active: start stream, ask to unlock
    Active --> Active: .connected → backfill chart + refresh 24h stats
```

## Testing

- `PaperTrader.xctestplan` has two configurations: **Default** and **Thread Sanitizer**. Code
  coverage is gathered for the app target.
- No test touches the network: REST goes through a `URLProtocol` stub and streams through a mock
  WebSocket client.
- UI tests (`PaperTraderUITests`) run on the Mock environment and find elements only by
  accessibility identifier; `PaperTraderScreens` holds the shared steps (ADR-015).
