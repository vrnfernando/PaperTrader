# Architecture Decision Records

Each record follows **Context → Decision → Consequences**. Records are append-only: a later
decision supersedes an earlier one by number instead of editing it.

---

## ADR-000: Clean Architecture with MVVM

**Status:** Accepted (Phase 0)

**Context.** The app mixes three concerns that change for different reasons: live market data
(REST + WebSocket, flaky networks), an offline trading engine with strict money rules, and a
SwiftUI presentation layer. The trading rules must be testable without a network, a database or
a UI.

**Decision.**
- Three layers. **Domain** (entities, value objects, use cases, repository protocols) imports
  only Foundation. **Data** implements Domain protocols with URLSession, SwiftData and Keychain.
  **Presentation** holds SwiftUI views and `@MainActor @Observable` view models.
- View models call use cases only, never repositories or clients.
- All wiring happens in one composition root, `AppContainer`, through initializer injection.
  There are no singletons apart from ones Apple forces.

**Consequences.**
- Domain and trading logic are unit-tested with plain mocks and an injected `Clock`.
- More types and protocols than a single-layer app; protocol seams are kept to the places tests
  or environments actually need them.

---

## ADR-001: DGCharts for the candlestick chart

**Status:** Accepted (Phase 0)

**Context.** The market screen needs a candlestick (K-line) chart with volume bars, pinch-zoom,
pan, a crosshair and cheap live updates of the newest candle. Swift Charts has no candlestick
mark; one can be built from `RectangleMark` + `RuleMark`, but large datasets, smooth pan/zoom and
live appends need significant custom work.

**Decision.** Use **DGCharts 5.x** (`CandleStickChartView` + `BarChartView`) through SPM,
wrapped in a `UIViewRepresentable`. The SwiftUI side talks to the chart through a
`CandleChartRendering` protocol so it can be swapped for Swift Charts later.

**Consequences.**
- One UIKit dependency, confined to a single representable bridge in Presentation.
- DGCharts plots `Double`. Conversion from `Decimal` happens only at the chart boundary and never
  feeds back into money calculations.

---

## ADR-002: Swift 6 language mode, complete strict concurrency, explicit isolation

**Status:** Accepted (Phase 0)

**Context.** The Xcode 26 template enabled `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and
"approachable concurrency" with Swift 5 mode. Default main-actor isolation would silently put
Domain types, the trading engine and data stores on the main actor, which works against the
actor-based design (a `TradingEngine` actor, `@ModelActor` stores, a stream actor).

**Decision.**
- `SWIFT_VERSION = 6.0`, `SWIFT_STRICT_CONCURRENCY = complete`, set at project level.
- Remove default main-actor isolation and approachable concurrency. Isolation is written out:
  view models and `AppContainer` are `@MainActor`; engine, stores and stream client are actors.
- `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`, so concurrency diagnostics cannot pile up.
- `MEMBER_IMPORT_VISIBILITY` stays on, so every file imports what it uses (e.g. `OSLog`).

**Consequences.** More explicit annotations, in exchange for isolation that is visible in code
review and checked by the compiler.

---

## ADR-003: Build configurations and environment selection

**Status:** Accepted (Phase 0)

**Context.** The app must run against live Binance data, and also fully offline for demos and
UI tests. Unit tests run inside the app as a test host and must never start networking.

**Decision.**
- Three build configurations: **Debug** and **Release** (live) and **Mock** (a copy of Debug).
  Shared schemes: `PaperTrader` (Debug) and `PaperTrader-Mock` (Mock).
- `Config/{Debug,Mock,Release}.xcconfig` set `APP_ENV = live | mock`. `Config/PaperTrader-Info.plist`
  is merged into the generated Info.plist and exposes it as the `AppEnvironment` key.
- `LaunchConfiguration` resolves the environment at launch. The `-UITestMode` argument forces
  `mock`, whatever the build configuration. `-ResetState` requests a clean slate. A missing or
  unknown value falls back to `live`.
- When the process hosts unit tests (`XCTestConfigurationFilePath` is set) the app shows an inert
  scene and starts no work.

**Consequences.** UI tests are deterministic on either scheme. Mock code and fixtures are compiled
into every configuration so `-UITestMode` works everywhere; this costs a little binary size.

---

## ADR-004: SwiftLint through the SwiftLintPlugins binary build-tool plugin

**Status:** Accepted (Phase 0)

**Context.** SwiftLint must run on every build with zero warnings. The `realm/SwiftLint` package
builds SwiftLint and SwiftSyntax from source, which slows clean builds considerably.

**Decision.** Use `SimplyDanny/SwiftLintPlugins` (the officially recommended plugin package, which
ships a prebuilt binary) pinned with `upToNextMinor` from 0.65.1. The plugin is applied to the
app, unit-test and UI-test targets. Configuration lives in `.swiftlint.yml`, including custom
rules that ban `print` and the string `USDT` inside `Text(...)`.

**Consequences.**
- Xcode asks once to trust the plugin. Command-line builds pass `-skipPackagePluginValidation`.
- Tests avoid force-unwraps too (`XCTUnwrap` instead), so one config serves every target.

---

## ADR-005: Source folders appear with their code

**Status:** Accepted (Phase 0)

**Context.** The project uses Xcode 16+ synchronized folders: every file under `PaperTrader/` is
part of the app target automatically. Git does not track empty folders, and a `.gitkeep` in each
planned folder is copied into the bundle, which fails the build with "Multiple commands produce
`.gitkeep`".

**Decision.** Create each folder from the planned layout (`docs/ARCHITECTURE.md`) in the phase
that adds its first source file. No placeholder files.

**Consequences.** Early phases show only part of the tree; the documented layout is the reference.

---

## ADR-006: Money precision, rounding and fees

**Status:** Accepted (Phase 1)

**Context.** Prices have 2 decimals (tickSize 0.01) and quantities 5 (stepSize 0.00001), so a
notional like `60512.34 × 0.00412 = 249.3108408` has 7. The brief asks for half-up cents and also
says to keep full precision and round only for display. A fee rate must be configurable.

**Decision.**
- Domain amounts are `Decimal` inside value types: `Money` (signed USD), `BTCAmount` (non-negative,
  truncated to 1 satoshi), `Price` (strictly positive). Cross-unit maths is only possible through
  typed operators (`Price × BTCAmount → Money`).
- Wallet balances, notionals and fees are stored at **full precision**. `Money.roundedToCents`
  (half-up, i.e. half away from zero) is used only for display. This keeps the conservation
  invariant `value before = value after + fee` exact.
- Quantities are always rounded **down** to `stepSize`. A USD-sized buy solves
  `qty × price × (1 + feeRate) ≤ spend`, so the fee fits inside the amount the user typed.
- Fees are charged **in USD on both sides** (added to a buy's cost, deducted from a sell's
  proceeds). BTC balances therefore stay exact multiples of `stepSize`, which is what lets "sell
  Max" leave exactly 0 BTC.
- Tests never write `Decimal` float literals (they go through `Double`); they parse strings with
  the `en_US_POSIX` locale.
- Persistence format (string vs scaled integer) is decided in Phase 4.

**Consequences.** No rounding drift between ledger and wallet. The UI must round for display.

---

## ADR-007: Injected `Clock` with a monotonic `uptime`

**Status:** Accepted (Phase 1)

**Context.** Quote freshness ("no older than 5 s") must ignore wall-clock changes and must keep
counting while the app is suspended. Tests need to control time.

**Decision.** The Domain `Clock` protocol exposes `now: Date` (timestamps) and `uptime: Duration`
(monotonic, for ages). `SystemClock` measures `uptime` with `ContinuousClock` from one
process-wide origin, so values from different instances compare, and sleep time is included.
The protocol keeps the name the brief uses; it shadows `Swift.Clock` inside the module, which is
written out in full where the standard-library protocol is meant. A quote whose age is negative is
treated as stale.

**Consequences.** Freshness is immune to clock skew; tests use `FixedClock` and never sleep.

---

## ADR-008: Pure order planning behind a `TradeExecuting` boundary

**Status:** Accepted (Phase 1)

**Context.** The trading engine (Phase 5) must be an actor that serializes orders, de-duplicates
`clientOrderId`s and saves atomically. The validation chain and the arithmetic should be testable
without any of that.

**Decision.**
- `OrderPlanner` is a pure value type: given an `OrderRequest`, a `Wallet`, `SymbolRules`,
  `TradingConfig` and a `MarketContext`, it runs the five checks in the specified order and returns
  an `ExecutionPlan` (the `Trade` plus the resulting `Wallet`) or a typed `TradingError`.
- `ExecuteMarketOrderUseCase` depends on a `TradeExecuting` protocol. The `TradingEngine` actor will
  implement it, owning the planner, idempotency and the atomic save.
- Refinements to the brief's illustrative protocols: stream accessors are methods that return a
  new subscriber stream on every call (an `AsyncStream` has a single consumer, so a shared property
  would split elements between consumers); `PortfolioRepository` adds `ledger()` (oldest first,
  for cost basis), snapshot access and a `changes()` stream; `MarketDataRepository` adds
  `cachedCandles(interval:)` for the offline chart.
- P&L naming: `Portfolio.totalPnL` is `totalValue − initialCapital` (the brief's
  "unrealizedPnL" formula). `unrealizedPnL` is the mark-to-market gain on BTC still held, so
  `totalPnL = realizedPnL + unrealizedPnL`, which is unit-tested.

**Consequences.** The engine in Phase 5 is thin orchestration around a heavily tested core.

---

## ADR-009: REST client behaviour under failure

**Status:** Accepted (Phase 2)

**Context.** Binance's public REST API rate-limits (429), bans abusive IPs (418), geo-blocks some
regions on `api.binance.com` (451) and, like any service, times out or returns 5xx. The brief
specifies the required response to each.

**Decision.**
- `URLSessionHTTPClient` (Core) returns transport errors as `NetworkError`. `BinanceRESTDataSource`
  (Data) maps them to the domain's `MarketDataError`, which carries the user-facing message.
  Cancellation always surfaces as `CancellationError` so callers can ignore it.
- **Host order:** `api.binance.com`, `data-api.binance.vision`, `api1`–`api4`. A 451, DNS or
  connect failure moves to the next untried host at once, without spending a retry or backing off.
  The host that answers is saved (`UserDefaults`) and tried first on the next launch.
- **Retries:** 5xx, timeouts and dropped connections retry up to 3 attempts in total, with
  exponential backoff and full jitter (0.5 s base, 30 s cap). Other 4xx responses and decode
  failures do not retry. Being offline fails immediately.
- **429:** the shared `RateLimiter` holds every request for `Retry-After` (seconds or HTTP date),
  then the request retries within the same 3-attempt budget.
- **418:** the limiter records a ban until `Retry-After` (120 s if absent). Until then every call
  fails with `ipBanned(until:)` without touching the network.
- **Weight:** `X-MBX-USED-WEIGHT-1M` is read from every response. Past 80 % of the 6,000-per-minute
  limit, the next request waits for the next minute window.
- **Exchange rules:** besides `PRICE_FILTER`, `LOT_SIZE` and `NOTIONAL`/`MIN_NOTIONAL`, the mapper
  applies `MARKET_LOT_SIZE` (Binance caps market orders at a lower `maxQty`) and honours the
  `NOTIONAL` filter's `applyMinToMarket` / `applyMaxToMarket` flags, as the real exchange does.
- **Parsing:** API numbers are parsed with a strict `Decimal(apiString:)` that accepts only plain
  decimal strings, because `Decimal(string:)` accepts trailing garbage such as `"1.5abc"`.
- **Session:** ephemeral, no HTTP cache, 10 s request timeout, `waitsForConnectivity = false`.
  Low Data Mode is left to Phase 7 (a lighter stream); REST calls are small and essential.
- **Split from caching:** this phase ships the remote data source only. The repository that adds
  the SwiftData candle cache, the cached and bundled `exchangeInfo` fallback, and
  `cachedCandles(interval:)` arrives with persistence in Phase 4.
- Test fixtures are real responses captured from `data-api.binance.vision` on 2026-12-03.

**Consequences.** Every row of the brief's HTTP-failure table is covered by a `URLProtocolStub`
test. Delays go through an injected `Sleeper`, so the suite never waits in real time.

---

## ADR-010: Live market stream

**Status:** Accepted (Phase 3)

**Context.** Prices, the forming candle and 24-hour stats come from Binance WebSocket streams.
Binance drops connections after 24 hours, sends `serverShutdown` before maintenance, limits
clients to 5 incoming messages per second and 300 connection attempts per 5 minutes per IP, and
may deliver frames twice or out of order around reconnects. Mobile networks come and go.

**Decision.**
- **One combined-stream socket:** `/stream?streams=btcusdt@trade/btcusdt@miniTicker/btcusdt@kline_<i>…`,
  with one kline stream per interval that currently has a subscriber. Interval changes on an open
  socket are sent as `SUBSCRIBE` / `UNSUBSCRIBE` requests; a new socket names the active intervals
  in its URL. Outgoing frames are spaced at least 250 ms apart (`OutboundThrottle`).
- **`BinanceStreamClient` is an actor** that owns a single run loop. `LiveMarketStream` gains
  `statsUpdates()`. Values fan out through `Broadcaster` / `KeyedBroadcaster` (lock-based, so
  subscribing is synchronous): every call returns a new `AsyncStream`, slow subscribers keep only
  the newest values, and a late subscriber first receives the latest value (state, tick, stats,
  candle).
- **Ordering:** `StreamSequencer` keeps a tick only when its trade id is above the last one kept,
  which also removes replays after a reconnect. Kline updates are ordered by open time, then by
  event time within one candle; consumers merge them with `CandleSeries.apply`.
- **Reconnect policy (`ReconnectPolicy.standard`):** full-jitter backoff 0.5 s, 1 s, 2 s … capped
  at 30 s. A connection that lived 60 s or more resets the counter; shorter ones keep growing it,
  so a flapping socket still backs off. `serverShutdown` and the 23 h 50 m rotation reconnect at
  once without backoff. A connection that never delivered a message moves to the next host
  (`stream.binance.com:9443`, `:443`, `data-stream.binance.vision`); one that worked keeps its host.
  At most 250 attempts per 5 minutes (`ConnectionAttemptBudget`).
- **Liveness:** a 1-second timer pings every 15 s and closes the socket after 10 s with no
  message (BTC trades arrive many times a second, so silence means a dead socket).
- **Connectivity:** `NWPathMonitor` drives the loop. When the path goes away the client publishes
  `.offline`, closes the socket and waits without spending attempts; when it returns it connects
  at once with the counter reset.
- **Malformed frames** are logged (`Log.stream`) and skipped; they never end the stream.
- **States:** `.connecting` for a first attempt, `.connected` on the first message (not on the
  handshake), `.reconnecting(attempt:)` during backoff, `.offline`, and `.idle` after `stop()`.
  `stop()` cancels every task, closes the socket and waits for the tasks to finish.
- **Testability:** the socket, connectivity, clock, sleeper and jitter are injected. Tests run the
  timer by calling `handleTick()` directly (`tickInterval: nil`), so nothing waits in real time.

**Consequences.** The stream recovers from drops, maintenance and network changes on its own while
staying inside Binance's connection limits. Backfilling candles missed while disconnected is the
chart's job (Phase 7), using REST and `CandleSeries.merge`. The app container wires the stream
when the features that consume it arrive.

---

## ADR-011: Persistence, ledger integrity and Keychain use

**Status:** Accepted (Phase 4)

**Context.** Balances and the ledger must survive relaunches without losing a fraction of a cent,
a trade must never be half-written, and the brief asks for a way to notice a wallet that was edited
outside the app. The app has no login, so every Keychain item needs a reason to be there.

**Decision.**
- **Amounts are stored as `String`** (`Decimal.description`) and read back with the strict
  `Decimal(apiString:)`. This keeps every digit `Decimal` holds (up to 38) with no fixed scale to
  choose, unlike scaled `Int64`, and a value that fails to parse surfaces as
  `PersistenceError.corruptRecord` instead of a guess. Round-trip tests cover 30-digit prices,
  `1e-30` fees and `0.1 + 0.2`.
- **Schema V1** (`PaperTraderSchemaV1`) with an empty `PaperTraderMigrationPlan` from day one:
  `WalletRecord` and `PortfolioSnapshotRecord` are single rows behind a unique key;
  `TradeRecord` carries a `sequence` so trades with the same `executedAt` keep their order;
  `CandleCacheRecord` holds one interval's newest 1,000 candles as one JSON payload (one write per
  fetch instead of 1,000 rows); `SymbolRulesRecord` holds the last rules per symbol.
- **Stores are `@ModelActor`s** (`PortfolioStore`, `MarketCacheStore`) on their own context with
  autosave off. Every write is one transaction: all changes, including the new seal, are saved
  together or rolled back together. A test hook (`setBeforeSave`) injects a failure just before
  the save to prove the rollback; it is `nil` in the app.
- **Idempotency backstop:** the store rejects a `clientOrderId` already in the ledger with
  `PersistenceError.duplicateOrder`, in addition to the engine's own check in Phase 5.
- **Seeding:** `loadWallet()` seeds $10,000 / 0 BTC when no wallet exists. Seeding runs on the
  store's actor and the wallet key is unique, so concurrent first loads still create one row;
  seeding never overwrites an existing wallet.
- **Ledger integrity:** an HMAC-SHA256 (CryptoKit) over a versioned text of the balances, the
  newest trade id and the trade count is stored with the wallet and recomputed on every write.
  `verifyIntegrity()` reports `.mismatch` when the balances are edited, a trade is deleted, the
  seal is missing, or the key is gone. `rebuildWalletFromLedger()` replays the ledger
  (`LedgerReplay`) and reseals; the UI offers that or a reset (Phase 7).
- **Keychain items** (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, data-protection
  keychain), each justified:
  1. `ledger-integrity-key`: the random 256-bit HMAC key, created on first use. Keeping it out of
     the database is what makes the seal meaningful.
  2. `app-lock-enabled`: the Face ID / Touch ID lock flag (Phase 7), so a backup edit cannot
     switch the lock off.
  3. `installation-id`: a random UUID for local diagnostics only; it is never sent anywhere.
  `SystemKeychainStore` updates on `errSecDuplicateItem`, reads `errSecItemNotFound` as `nil`, and
  maps `errSecInteractionNotAllowed` to `KeychainError.interactionNotAllowed` so callers can retry
  after unlock. Its Security calls are injected so every status path is unit-tested; one test also
  uses the real simulator Keychain.
- **Market data cache:** `BinanceMarketDataRepository` caches every candle fetch and every rules
  fetch. Rules fall back to the cached copy, then to `exchangeInfo_BTCUSDT.json` in the app bundle.
  Cache failures are logged and never fail a request the network answered.

**Consequences.** Because the key is device-only, restoring a backup onto a new device yields a
`.mismatch` on first launch; rebuilding from the ledger recovers it without data loss. Wiring the
container and repositories into `AppContainer` happens when the features that use them arrive.

---

## ADR-012: The trading engine

**Status:** Accepted (Phase 5)

**Context.** Orders arrive from the UI, possibly overlapping (double taps, fast repeated orders).
An actor alone does not serialize work: it suspends at every `await` (loading the wallet, saving),
and another call can run in between and plan against the same balances.

**Decision.**
- `TradingEngine` is an actor implementing `TradeExecuting` and `AccountResetting`. It is the only
  code that changes balances: orders, `resetAccount()` and `rebuildWalletFromLedger()` all go
  through it. `ResetAccountUseCase` now depends on `AccountResetting` instead of the repository.
- **Serialized queue:** every operation is chained behind the previous one (`enqueue`), so each
  finishes, save included, before the next starts. The work runs in its own task, so a caller that
  is cancelled mid-order cannot leave it half done. A test that bypasses the queue fails the
  concurrency, value-conservation and duplicate tests, which proves they guard it.
- **Per order:** reload the wallet from the repository (so resets and rebuilds are always seen),
  run `OrderPlanner` at exactly the captured `PriceQuote` with the clock's `uptime` and `now`, then
  save the trade and wallet in one repository transaction.
- **Idempotency:** `clientOrderId`s that executed are remembered in memory; after a relaunch the
  repository's `PersistenceError.duplicateOrder` gives the same answer. A failed save does not
  mark the id, so the same order can be retried.
- **Errors** are typed `TradingError`: planner errors pass through; any storage error becomes
  `.persistenceFailed` with balances unchanged; rules that cannot be loaded (network, cache and
  bundle all failed) become the new `.rulesUnavailable`.
- **Market state:** rules are loaded once from `MarketDataRepository` and can be replaced with
  `updateRules`. The stream connection flag follows `LiveMarketStream.connectionStates()` via
  `observeStream`, or is set directly.

**Consequences.** 100 concurrent orders, against both a suspending mock and the real SwiftData
store, never overspend, keep `usd + btc × price` equal to the start minus fees, and leave a ledger
that replays to the stored wallet with a valid integrity seal.

## ADR-013: UI layer, design system and the Mock market

**Status:** Accepted (Phase 6)

**Context.** The screens must stay smooth while the stream delivers many ticks a second, never let
a stale or offline price reach the Buy button, and look native on iOS 26 (Liquid Glass) while
still supporting iOS 17. Previews and UI tests need a market that moves without the network.

**Decision.**
- **ViewModels** are `@MainActor @Observable final class`, owned by their view as `@State`, built
  by `AppContainer` factories from use cases and repositories. Each screen has one state enum
  (`ChartState`, `PortfolioViewModel.State`, `HistoryViewModel.State`, `TradeViewModel.Phase`).
  Long-running work is a single `run()` called from `.task {}`, so SwiftUI cancels it with the view.
- **Tick throttle:** ticks are stored at full rate but published to the UI by a display timer
  (Market 125 ms, Trade 250 ms); the first price shows at once. The timer is injectable
  (`nil` in tests, which call `flushDisplay()` / `refresh()` directly).
- **Interval switch:** `select(_:)` cancels the previous load task and bumps a generation counter;
  a late response or live candle for an older generation is dropped. The live candle subscription
  is created before the REST load so no update between the two is lost.
- **Trading guard:** `TradeViewModel.canReview` needs a connected stream, a quote younger than
  `TradingConfig.maxQuoteAge`, and a successful `OrderPlanner` preview. Market-state problems show
  in a banner; input problems show inline. Review locks the current quote into an `OrderRequest`;
  Confirm sends exactly that request, and the engine re-checks freshness at execution time.
- **Design system:** `glassContainer()` uses `glassEffect` on iOS 26, `ultraThinMaterial` below,
  and an opaque surface under Reduce Transparency. Up/down always pair color with ▲/▼ glyphs and
  spoken words; price flash and background motion stop under Reduce Motion; tap targets are ≥ 44 pt.
- **Chart:** DGCharts `CombinedChartView` (candles + volume) in a `UIViewRepresentable` that updates
  the last entry in place or appends one, instead of rebuilding the data set on every tick. It
  stops following the latest candle when the user pans and offers "Jump to now". VoiceOver gets an
  `AXChartDescriptor` with a summary and Audio Graph data.
- **Mock environment:** `SyntheticMarket` is a seeded random walk (history generated backwards so
  it ends at the live price) behind `ReplayMarketStream` and `MockMarketDataSource`. It uses its own
  store and Keychain service, so it never mixes with live data. Previews use the same market with
  in-memory repositories (`PreviewData`).
- `AppContainer` builds services lazily and the app shows an empty scene when hosting unit tests,
  so tests never open the real store or the network.

**Consequences.** UI updates are bounded regardless of tick rate; the Buy path cannot use a stale
or offline price; screens and previews run fully offline. ViewModel tests cover state
transitions, the throttle, validation messages, the stale/offline guard, the confirmation flow and
interval-switch cancellation.

## ADR-014: Resilience, lifecycle and app lock

**Status:** Accepted (Phase 7)

**Context.** The app must survive dropped connections, silent sockets and trips to the
background without showing a chart with holes, a price that is no longer live, or letting a
stale quote reach an order. Phase 3 made the stream reconnect; the screens still had to catch up.

**Decision.**
- **Backfill on every (re)connect.** `MarketViewModel` watches the connection state; each
  transition to `.connected` (first connect, reconnect, return from background) runs `resync()`:
  `BackfillChartUseCase` fetches klines from the chart's last `openTime` *inclusive* (so the
  formerly forming candle is replaced by its final version) and merges them by `openTime`. A gap
  longer than one REST page (1,000 candles) replaces the series with fresh history instead, so the
  result never has a hole. The 24-hour stats are refetched at the same time. A cached (stale)
  chart becomes live after a successful backfill; a failed chart reloads. Backfilled candles are
  also merged into the SwiftData cache.
- **Lifecycle.** `AppViewModel` (above the tabs) maps `ScenePhase` to `AppPhase`. Background closes
  the socket (`stream.stop()`); active again calls `stream.start()`, whose `.connected` drives the
  resync above. Phase changes run through a serial queue so a fast background → active can never
  start the stream before the previous stop has finished. `.inactive` (Control Center, the Face ID
  sheet) changes nothing.
- **Trading while disconnected** stays disabled by the existing guards: the Trade sheet needs a
  connected stream and a quote younger than 5 s, and the engine re-checks both at execution.
- **App lock.** `DeviceAuthenticating` wraps `LocalAuthentication` with
  `.deviceOwnerAuthentication` (biometrics with passcode fallback). When enabled (flag in
  Keychain, ADR-011) the app locks at launch and on entering the background, and asks to unlock
  when it becomes active; a full-screen cover hides balances meanwhile. Turning the lock on needs
  a device passcode and one successful authentication, so users can't lock themselves out by
  mistake. UI tests never lock.
- **Ledger recovery.** On launch the ledger seal is verified; a mismatch shows an alert offering
  to rebuild balances from the ledger (through the engine's queue) or to reset the account.
- **Debug simulations** (Mock environment, DEBUG builds only): `-SimulateOffline`,
  `-SimulateStalePrice`, `-SimulateRateLimit`, `-SimulateGeoBlock`.
- **Accessibility and localization.** Balances and %-chips reflow at accessibility text sizes;
  numeric transitions respect Reduce Motion; users pick Dark (default), Light or System. All
  user-facing strings live in an English `Localizable.xcstrings` (plus `InfoPlist.xcstrings` for the
  Face ID prompt); non-language strings use `Text(verbatim:)`.

**Consequences.** An integration test over the real view models, engine, repository and Mock
market drops the connection, lets minutes pass, reconnects and checks: trading paused, the chart
is continuous to the current minute with no duplicate candles, and an order succeeds after the
next tick. A second test does the same through a background → foreground cycle. Removing the
reconnect resync makes both fail.

## ADR-015: UI tests

**Status:** Accepted (Phase 8)

**Context.** The key user journeys must be checked end to end on a device build, without the
network and without breaking whenever copy or formatting changes.

**Decision.**
- XCUITests run against the **Mock** environment: `-UITestMode` forces it in any scheme, and the
  `PaperTrader-Mock` scheme uses the same test plan (Default + Thread Sanitizer). Each test launches
  with `-ResetState` (except the relaunch step) and pins `-AppleLanguages (en) -AppleLocale en_US`
  so formatted amounts are predictable.
- Elements are found **only by accessibility identifier**, never by visible text. Values are read
  from the element's accessibility *value*; balance rows and `LabeledValue` are now single
  accessibility elements (label = title, value = amount), which also reads better in VoiceOver.
  Tabs are selected by position.
- `PaperTraderScreens` wraps the identifiers in small, intention-revealing steps (open the trade
  sheet, enter an amount, review and confirm, read a balance), so each test reads as a user flow.
- **Dropping the feed:** the Mock environment shows a Developer section in Settings with a
  "Simulate connection drop" switch (`settings.simulateDrop`), backed by a `ConnectionSimulating`
  port that only `ReplayMarketStream` implements. Live builds never show it.
- **Settling:** in UI-test mode UIKit animations are off and decorative motion (background drift,
  price flash, skeleton pulse) is paused through an `allowsDecorativeMotion` environment value, so
  XCUITest isn't waiting on endless animations between steps.
- Amounts that depend on the synthetic price (e.g. USD after a $1,000 buy) are checked by range,
  not exact value.

**Consequences.** Five flows are covered: launch shows $10,000.00 and a chart; a $1,000 buy updates
balances and adds one history row; selling Max returns BTC to 0; the offline banner appears (and
trading pauses) when the feed drops, and clears when it returns; balances and history survive a
relaunch. They passed five iterations in a row, and take under 30 s each even under Thread
Sanitizer.

---

## ADR-016: Chart price axis and Market screen lifetime

**Status:** Accepted (Phase 9)

**Context.** While taking the release screenshots, two Market screen bugs showed up that tests
had not caught:
1. The chart sometimes drew only the newest one or two candles, with a price axis spanning just
   their range. DGCharts' `autoScaleMinMaxEnabled` rescales the axis at draw time. On a newly
   created chart the first render runs before layout, when the view has no size, so DGCharts
   defers `moveViewToX` until layout. Any fit made then covers the wrong candles, and the real
   ones are clipped.
2. After leaving the Market tab and coming back, the chart could stay on its loading skeleton, or
   stop receiving live candles. SwiftUI starts the new `.task` before the cancelled one has
   finished. The old `run()` then cancelled the chart task that the new `run()` had just started.

**Decision.**
- Turn off DGCharts auto-scaling. The coordinator fits the right (price) axis to the high and low
  of the candles in view, plus 8 % padding, after every render, pan and zoom. It also fits again
  in `layoutSubviews` of a small `CombinedChartView` subclass (`PriceChartView`), so the first fit
  after layout is correct. A fit that would not change the axis does nothing.
- `moveViewToX` gets the viewport's *left* edge (`count − visibleXRange`), so following the latest
  candle keeps it at the right edge.
- `MarketViewModel.run()` numbers each call. Only the newest run may cancel the chart and resync
  tasks when it ends. A regression test cancels one run and starts another straight away, then
  checks that live candles still arrive and that the chart is not reloaded.

**Consequences.** The axis always matches what is on screen, including after interval switches,
reconnects, backfills and tab changes. The fit walks at most the visible window (≤ 120 candles), so
it stays cheap even on every layout pass. Volume keeps its own hidden left axis.
