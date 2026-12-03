import Foundation
import OSLog
import SwiftData

/// The services the app runs on, built once per launch for one environment.
struct AppServices: Sendable {
    let environment: AppEnvironment
    let clock: any Clock
    let config: TradingConfig
    let marketData: any MarketDataRepository
    let stream: any LiveMarketStream
    let portfolio: SwiftDataPortfolioRepository
    let engine: TradingEngine
    let secureSettings: SecureSettings
    let authenticator: any DeviceAuthenticating
    /// Present in the Mock environment, for simulating connection drops.
    let replayStream: ReplayMarketStream?

    var loadChart: any LoadChartUseCase { DefaultLoadChartUseCase(repository: marketData) }
    var backfillChart: any BackfillChartUseCase { DefaultBackfillChartUseCase(repository: marketData, clock: clock) }
    var executeOrder: any ExecuteMarketOrderUseCase { DefaultExecuteMarketOrderUseCase(executor: engine) }
    var resetAccount: any ResetAccountUseCase { DefaultResetAccountUseCase(resetter: engine) }
    var observePortfolio: any ObservePortfolioUseCase {
        DefaultObservePortfolioUseCase(repository: portfolio, stream: stream, clock: clock, initialCapital: config.initialCapital)
    }
}

/// Composition root. The only place where concrete implementations are chosen and wired.
///
/// Dependencies are created here and passed down through initializers; nothing else in the
/// app reaches for shared instances. Services are built on first use, so hosting unit tests
/// opens no database and starts no network.
@MainActor
final class AppContainer {
    let configuration: LaunchConfiguration
    private var built: Result<AppServices, any Error>?
    private var started = false

    init(configuration: LaunchConfiguration) {
        self.configuration = configuration
        Log.app.info(
            "Container ready: env=\(configuration.environment.rawValue, privacy: .public) uiTest=\(configuration.isUITestMode)"
        )
    }

    /// The services, or the error that stopped them being built (e.g. an unreadable store).
    var services: Result<AppServices, any Error> {
        if let built { return built }
        let result = Result { try Self.makeServices(for: configuration) }
        if case .failure(let error) = result {
            Log.app.fault("Building services failed: \(String(describing: error), privacy: .public)")
        }
        built = result
        return result
    }

    /// Seeds the wallet, applies `-ResetState`, and starts the live stream. Runs once.
    func start() async {
        guard !started, case .success(let services) = services else { return }
        started = true
        do {
            if configuration.shouldResetState {
                try await services.portfolio.reset(to: services.config.initialWallet)
            }
            try await services.portfolio.seedIfNeeded()
        } catch {
            Log.app.error("Preparing the wallet failed: \(String(describing: error), privacy: .public)")
        }
        await services.engine.observeStream(services.stream)
        await services.stream.start()
        if let replay = services.replayStream {
            let simulations = configuration.simulations
            if simulations.contains(.offline) { await replay.setDropped(true) }
            if simulations.contains(.stalePrice) { await replay.setSilent(true) }
        }
    }

    // MARK: - Factories

    func makeAppViewModel(_ services: AppServices) -> AppViewModel {
        AppViewModel(
            dependencies: AppViewModel.Dependencies(
                prepare: { [weak self] in await self?.start() },
                stream: services.stream,
                portfolio: services.portfolio,
                recoverer: services.engine,
                resetAccount: services.resetAccount,
                secureSettings: services.secureSettings,
                authenticator: services.authenticator
            ),
            allowsAppLock: !configuration.isUITestMode
        )
    }

    func makeMarketViewModel(_ services: AppServices) -> MarketViewModel {
        MarketViewModel(
            loadChart: services.loadChart,
            backfill: services.backfillChart,
            marketData: services.marketData,
            stream: services.stream,
            clock: services.clock
        )
    }

    func makeTradeViewModel(_ services: AppServices) -> TradeViewModel {
        TradeViewModel(
            executeOrder: services.executeOrder,
            portfolio: services.portfolio,
            marketData: services.marketData,
            stream: services.stream,
            clock: services.clock,
            config: services.config
        )
    }

    func makePortfolioViewModel(_ services: AppServices) -> PortfolioViewModel {
        PortfolioViewModel(observePortfolio: services.observePortfolio)
    }

    func makeHistoryViewModel(_ services: AppServices) -> HistoryViewModel {
        HistoryViewModel(repository: services.portfolio)
    }

    func makeSettingsViewModel(_ services: AppServices) -> SettingsViewModel {
        SettingsViewModel(
            resetAccount: services.resetAccount,
            secureSettings: services.secureSettings,
            authenticator: services.authenticator,
            environment: services.environment,
            connectionSimulator: services.replayStream
        )
    }

    // MARK: - Wiring

    private static func makeServices(for configuration: LaunchConfiguration) throws -> AppServices {
        let clock = SystemClock()
        let config = TradingConfig.standard
        let isMock = configuration.environment == .mock
        let storeName = isMock ? "PaperTrader-Mock" : "PaperTrader"
        let container = try PersistenceStack.makeContainer(named: storeName)
        let keychain = SystemKeychainStore(service: SystemKeychainStore.defaultService + (isMock ? ".mock" : ""))
        let portfolio = SwiftDataPortfolioRepository(
            store: PortfolioStore(modelContainer: container),
            signer: HMACLedgerSigner(keychain: keychain),
            clock: clock,
            initialWallet: config.initialWallet
        )
        let cache = MarketCacheStore(modelContainer: container)

        let remote: any MarketDataRemoteSource
        let stream: any LiveMarketStream
        var replayStream: ReplayMarketStream?
        if isMock {
            guard let market = SyntheticMarket() else { throw MarketDataError.invalidResponse }
            var source = MockMarketDataSource(market: market, clock: clock)
            if configuration.simulations.contains(.rateLimited) { source.failure = .rateLimited(retryAfter: .seconds(60)) }
            if configuration.simulations.contains(.geoBlocked) { source.failure = .regionRestricted }
            remote = source
            let replay = ReplayMarketStream(market: market, clock: clock)
            replayStream = replay
            stream = replay
        } else {
            remote = BinanceRESTDataSource(client: makeHTTPClient(clock: clock), clock: clock)
            stream = BinanceStreamClient(dependencies: .init(
                socket: URLSessionWebSocketClient(),
                connectivity: NWPathConnectivityMonitor(),
                clock: clock
            ))
        }
        let marketData = BinanceMarketDataRepository(remote: remote, cache: cache, clock: clock)
        let engine = TradingEngine(repository: portfolio, marketData: marketData, clock: clock, config: config)

        return AppServices(
            environment: configuration.environment,
            clock: clock,
            config: config,
            marketData: marketData,
            stream: stream,
            portfolio: portfolio,
            engine: engine,
            secureSettings: SecureSettings(keychain: keychain),
            authenticator: LocalDeviceAuthenticator(),
            replayStream: replayStream
        )
    }

    private static func makeHTTPClient(clock: any Clock) -> URLSessionHTTPClient {
        let sleeper = TaskSleeper()
        return URLSessionHTTPClient(
            session: URLSessionHTTPClient.makeSession(),
            failover: HostFailover(hosts: BinanceEndpoints.restHosts, store: UserDefaultsHostStore(key: "preferredRESTHost")),
            rateLimiter: RateLimiter(clock: clock, sleeper: sleeper),
            sleeper: sleeper,
            jitter: SystemJitter(),
            clock: clock
        )
    }
}

extension ReplayMarketStream: ConnectionSimulating {}
