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
