# PaperTrader

Practise trading bitcoin against US dollars with live Binance prices, a candlestick chart and a
$10,000 simulated account. Nothing ever leaves your device.

<p align="center">
  <img src="docs/media/market.png" width="200" alt="Market screen with live price and candlestick chart">
  <img src="docs/media/trade.png" width="200" alt="Trade sheet with a $2,500 buy">
  <img src="docs/media/portfolio.png" width="200" alt="Portfolio with balances and profit and loss">
  <img src="docs/media/history.png" width="200" alt="Trade history grouped by day">
</p>

<p align="center">
  <img src="docs/media/buy-flow.gif" width="240" alt="Buying bitcoin, from the market screen to the history">
  <img src="docs/media/offline.png" width="200" alt="Offline banner with trading paused">
  <img src="docs/media/settings.png" width="200" alt="Settings with reset, Face ID lock and theme">
</p>

## Features

- **Live market:** BTC/USD price from the Binance trade stream, 24-hour high, low, change and
  volume, and a connection pill (Live, Reconnecting, Offline).
- **Candlestick chart** (DGCharts) with volume, 1m / 5m / 15m / 1h / 4h / 1d intervals, pan and
  pinch, an OHLC tooltip, "Jump to now", and live updates of the forming candle.
- **Market orders** in USD or BTC, with 25 / 50 / 75 % / Max shortcuts. The review step locks the
  quote; the trade fills at exactly that trade price, with no network call, or is refused if the
  quote has gone stale.
- **Portfolio:** USD and BTC balances, total value, average cost, unrealized and realized P&L,
  and an allocation ring. Valued at the last-known price when offline, and labelled as such.
- **History:** every fill, grouped by day, paginated, with a detail view.
- **Resilient by design:** automatic reconnects, chart backfill after a gap, host failover when
  Binance is region-blocked, and trading paused whenever the live price is missing.
- **Safe storage:** SwiftData ledger with all money as `Decimal`, an HMAC seal (key in the
  Keychain) that detects edited balances, and an optional Face ID / Touch ID app lock.
- **Liquid Glass** on iOS 26, with a material fallback on iOS 17–18 and a solid one under Reduce
  Transparency. Dark by default, with Light and System themes.
- **Accessible:** VoiceOver labels and values, an Audio Graph for the chart, Dynamic Type, and
  Reduce Motion respected everywhere.
- **Mock environment:** a fully offline build with a synthetic market, for demos, UI tests and
  reproducing failures on demand.

## Requirements

| | |
|---|---|
| macOS | 15.6 (Sequoia) or later |
| Xcode | 26 or later (Swift 6) |
| Deployment target | iOS 17.0 |
| Simulator | Any iPhone simulator; screenshots use iPhone 17 (iOS 26) |

Dependencies come through Swift Package Manager: [DGCharts](https://github.com/ChartsOrg/Charts)
and [SwiftLintPlugins](https://github.com/SimplyDanny/SwiftLintPlugins). Nothing to install by hand.

## Getting started

```bash
git clone <repo-url>
cd PaperTrader
open PaperTrader.xcodeproj   # SPM resolves DGCharts and SwiftLint automatically
```

1. Pick a scheme:
   - **PaperTrader**: live Binance data.
   - **PaperTrader-Mock**: fully offline, with a synthetic market. It works anywhere, including
     on a plane.
2. On the first build Xcode asks you to trust **SwiftLintBuildToolPlugin**. Choose
   *Trust & Enable*.
3. Press ⌘R with an iPhone simulator selected.

You start with $10,000.00 and 0 BTC. To start over, use **Settings → Reset Account**.

## Running tests

Press ⌘U in Xcode, or run the same test plan from the command line:

```bash
xcodebuild test -project PaperTrader.xcodeproj -scheme PaperTrader \
  -destination 'platform=iOS Simulator,name=iPhone 17' -skipPackagePluginValidation
```

- `PaperTrader.xctestplan` runs everything twice: once normally and once under Thread Sanitizer.
  Add `-only-test-configuration Default` for a quicker run.
- About 300 unit and integration tests, plus 5 UI flows (launch, buy, sell Max, offline banner,
  relaunch persistence).
- **No test touches the network.** REST goes through a `URLProtocol` stub, the stream through a
  mock WebSocket, and UI tests run on the Mock environment.
- `-skipPackagePluginValidation` trusts the SwiftLint plugin on the command line, where Xcode's
  prompt cannot appear.

## Architecture

Clean Architecture with MVVM. The Domain layer is pure Swift (Foundation only); Data implements
its repository protocols; SwiftUI views talk to `@MainActor @Observable` view models, which call
use cases. `AppContainer` is the only place that wires concrete types.

```mermaid
flowchart LR
    subgraph Binance
        REST[REST /klines /ticker /exchangeInfo]
        WS[WebSocket trade / miniTicker / kline]
    end
    subgraph Data
        RC[REST client<br/>retry · rate limit · host failover]
        SC[BinanceStreamClient actor<br/>reconnect · watchdog · sequencer]
        MR[BinanceMarketDataRepository]
        PR[SwiftDataPortfolioRepository]
        DB[(SwiftData<br/>ledger · wallet · candle cache)]
        KC[(Keychain<br/>HMAC key · lock flag)]
    end
    subgraph Domain
        UC[Use cases<br/>LoadChart · BackfillChart<br/>ExecuteMarketOrder · ObservePortfolio]
        ENG[TradingEngine actor<br/>OrderPlanner · CostBasis]
    end
    subgraph Presentation
        CH[Market: chart + price]
        TR[Trade sheet]
        PF[Portfolio · History]
    end

    REST --> RC --> MR --> UC --> CH
    MR <--> DB
    WS --> SC -->|price ticks · candles · stats| CH
    SC -->|latest trade price| ENG
    TR --> UC --> ENG -->|one transaction + HMAC seal| PR --> DB
    PR --> KC
    PR -->|changes| PF
```

More detail, including the layer diagram, concurrency model and source layout, is in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Key technical decisions

Every decision is recorded in [docs/DECISIONS.md](docs/DECISIONS.md). The ones that shape the app
most:

- **DGCharts for candlesticks** ([ADR-001](docs/DECISIONS.md#adr-001-dgcharts-for-the-candlestick-chart)):
  Swift Charts has no candlestick mark and struggles with hundreds of live-updating entries. The
  chart updates incrementally and fits the price axis to the candles in view
  ([ADR-016](docs/DECISIONS.md#adr-016-chart-price-axis-and-market-screen-lifetime)).
- **`Decimal` everywhere money moves** ([ADR-006](docs/DECISIONS.md#adr-006-money-precision-rounding-and-fees),
  [ADR-011](docs/DECISIONS.md#adr-011-persistence-ledger-integrity-and-keychain-use)): typed `Money`,
  `BTCAmount` and `Price`, full precision in the ledger (rounded to cents only for display),
  quantities rounded down to the exchange step, and amounts stored as decimal strings so no digit
  is lost. `Double` appears only for chart coordinates.
- **An actor trading engine** ([ADR-008](docs/DECISIONS.md#adr-008-pure-order-planning-behind-a-tradeexecuting-boundary),
  [ADR-012](docs/DECISIONS.md#adr-012-the-trading-engine)): a pure `OrderPlanner` validates and sizes
  the order; the `TradingEngine` actor serializes fills, checks quote freshness, rejects duplicate
  orders and writes each trade in one transaction.
- **HMAC ledger seal + Keychain** ([ADR-011](docs/DECISIONS.md#adr-011-persistence-ledger-integrity-and-keychain-use)):
  balances are sealed with HMAC-SHA256 under a device-only Keychain key. A mismatch at launch
  offers a rebuild from the ledger or a reset.
- **Reconnect strategy** ([ADR-010](docs/DECISIONS.md#adr-010-live-market-stream),
  [ADR-014](docs/DECISIONS.md#adr-014-resilience-lifecycle-and-app-lock)): full-jitter backoff
  capped at 30 s, a 10 s silence watchdog, proactive rotation before the 24 h limit, and a chart
  backfill plus stats refresh on every reconnect.

## How real-world issues are handled

| Situation | What the app does |
|---|---|
| Cold start with no network | Cached candles with "Last updated hh:mm", last-known price, Offline banner, trading disabled, portfolio marked as an estimate |
| Network drops mid-session | `NWPathMonitor` drives `connected → reconnecting → offline`; banner shown; Buy/Sell disabled once the quote is stale |
| Socket open but silent | Ping every 15 s; no message for 10 s closes the socket and reconnects |
| Reconnecting | Backoff 0.5 s, 1 s, 2 s … capped at 30 s with full jitter, reset after 60 s of stability, ≤ 250 attempts per 5 min |
| 24 h limit / `serverShutdown` | Reconnects at once; rotates the socket at 23 h 50 m |
| Gap between history and stream | On every (re)connect, fetches klines from the last `openTime` and merges by `openTime`: no duplicates, no holes |
| Duplicate or out-of-order frames | Trade ticks kept only if their id is newer; klines replace the candle with the same `openTime` |
| Message flood | Engine keeps every tick; the UI publishes at most ~8 per second |
| App backgrounded | Socket closed, app locked if enabled; on return: reconnect, backfill, refresh stats |
| Interval switch | Cancels the old load, resubscribes (throttled), shows a skeleton, ignores late responses |
| 429 / 418 | Waits for `Retry-After`; a 418 stops all REST calls until the ban ends, with a clear message |
| 451 / host down | Fails over to `data-api.binance.vision` and `api1`–`api4`, and remembers the host that worked |
| 5xx / timeout | Up to 3 attempts with exponential backoff and jitter |
| Malformed payload | Logged with `os.Logger` and skipped; the stream stays up |
| Memory | At most 1,000 candles per interval in memory and in the cache |
| Clock skew | Candles use server event time; freshness uses the monotonic clock |

## Branching and commits

- `main` is release-ready and tagged per milestone (`v0.1.0`, `v0.2.0`, `v1.0.0`); `develop` is
  the integration branch.
- Work happens on `feature/<NN>-<name>` (one per phase) and `fix/<name>` branches, merged into
  `develop` with `--no-ff`, and from `develop` into `main` for a release.
- Commits follow [Conventional Commits](https://www.conventionalcommits.org/) (`feat(trade): …`,
  `fix(chart): …`, `test(ui): …`, `docs: …`). Every commit builds; the full test plan and SwiftLint
  pass before a merge.

## Known limitations and future work

- Market orders only. Limit and stop orders would need an order book and a matching loop.
- One symbol (BTC/USDT, shown as USD). Multiple symbols need per-symbol rules, streams and wallets.
- No widgets and no Live Activity for the price yet.
- Low Data Mode is not special-cased: the app uses the same stream on constrained networks.
- Fees are supported (ADR-006) but set to zero, with no setting to change them, and there is no
  slippage model.
- iPhone only; iPad layouts and landscape are not tuned.
- English only, although every string is in a String Catalog ready for translation.

## Troubleshooting

**"Region restricted" / HTTP 451.** Binance blocks some regions (for example US IP addresses) on
`api.binance.com`. The app moves to `data-api.binance.vision`, then `api1`–`api4.binance.com`
automatically, and remembers the host that answered. If every host fails, you see the cached chart
and an Offline banner. Use the **PaperTrader-Mock** scheme to work without Binance at all.

**No prices in the simulator.** The simulator uses your Mac's network, so check that the Mac is
online and that a VPN, proxy or firewall isn't blocking `stream.binance.com` (ports 9443 and 443)
or `data-stream.binance.vision`. The pill at the top of the Market screen shows the stream state.
The Mock scheme needs no network.

**Reset app data.**
- In the app: **Settings → Reset Account** restores $10,000.00 and 0 BTC and clears the history.
- From Xcode: edit the scheme and add the launch argument `-ResetState`, which wipes all stored
  data on launch. You can also delete the app from the simulator.
- A "Your balances need attention" alert at launch means stored balances no longer match their
  seal (for example after restoring a backup on another device). Choose **Rebuild from history**,
  or **Reset Account**.

**Reproduce failures on demand** (Mock scheme, Debug builds): add `-SimulateOffline`,
`-SimulateStalePrice`, `-SimulateRateLimit` or `-SimulateGeoBlock` as launch arguments, or use
**Settings → Developer → Simulate connection drop**.

**The build stops at "SwiftLintBuildToolPlugin".** Trust the plugin when Xcode asks, or pass
`-skipPackagePluginValidation` to `xcodebuild`.

## Disclaimer

PaperTrader is a simulator. No real money is involved, and no orders are ever sent to an exchange.
Market data comes from the Binance public API. "USD" values are based on the BTC/USDT market.
Nothing in this app is financial advice.
