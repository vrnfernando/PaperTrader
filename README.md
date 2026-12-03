# PaperTrader

A SwiftUI paper-trading simulator for BTC/USD with live market data and a fully offline trading
engine.

> Work in progress. This README is completed in Phase 9.

## Requirements

- macOS with Xcode 26 or later
- iOS 17.0+ deployment target; any iPhone simulator

## Getting started

```bash
git clone <repo-url>
cd PaperTrader
open PaperTrader.xcodeproj   # SPM resolves DGCharts and SwiftLint automatically
```

- Choose a scheme: **PaperTrader** (live Binance data) or **PaperTrader-Mock** (fully offline).
- The first build asks you to trust the **SwiftLintBuildToolPlugin**. Choose *Trust & Enable*.
- Run with ⌘R on an iPhone simulator.

## Running tests

Press ⌘U in Xcode, or from the command line:

```bash
xcodebuild test -project PaperTrader.xcodeproj -scheme PaperTrader \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -skipPackagePluginValidation
```

The test plan runs every test twice: once normally and once with Thread Sanitizer. Add
`-only-test-configuration Default` for a quicker run.

## Documentation

- [Architecture](docs/ARCHITECTURE.md)
- [Decision records](docs/DECISIONS.md)

## Branching and commits

- `main` is release-ready and tagged per milestone; `develop` is the integration branch.
- Work happens on `feature/<phase>-<name>` and `fix/<name>` branches, merged with `--no-ff`.
- Commits follow [Conventional Commits](https://www.conventionalcommits.org/).

## Disclaimer

This is a simulator. No real funds are involved and no orders are sent to any exchange. Market
data comes from the Binance public API; "USD" values are based on the BTCUSDT market.
