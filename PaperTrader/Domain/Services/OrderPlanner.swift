import Foundation

/// Market state at the moment an order is evaluated.
struct MarketContext: Hashable, Sendable {
    let isStreamConnected: Bool
    /// `Clock.uptime` now; compared with `PriceQuote.receivedAt`.
    let uptime: Duration
    /// `Clock.now`; becomes `Trade.executedAt`.
    let now: Date
}

/// A validated order: the ledger entry and the wallet it produces. Both are saved together.
struct ExecutionPlan: Hashable, Sendable {
    let trade: Trade
    let resultingWallet: Wallet
}

/// Validates a market order and works out its exact effect. Pure: no I/O, no shared state.
///
/// Checks run in a fixed order: quote freshness, stream connection, quantity against
/// `LOT_SIZE` after rounding down to `stepSize`, notional against `NOTIONAL`, then funds.
struct OrderPlanner: Sendable {
    let rules: SymbolRules
    let config: TradingConfig

    func plan(
        _ request: OrderRequest,
        wallet: Wallet,
        context: MarketContext,
        tradeID: UUID = UUID()
    ) throws(TradingError) -> ExecutionPlan {
        let age = request.quote.age(atUptime: context.uptime)
        guard age >= .zero, age <= config.maxQuoteAge else { throw .stalePrice(age: age) }
        guard context.isStreamConnected else { throw .streamDisconnected }

        let price = request.quote.price
        let quantity = try quantity(for: request, at: price)
        let notional = price * quantity
        if notional < rules.minNotional { throw .notionalBelowMinimum(minimum: rules.minNotional) }
        if let maximum = rules.maxNotional, notional > maximum { throw .notionalAboveMaximum(maximum: maximum) }

        let fee = notional * config.feeRate
        let resulting = try settle(request.side, quantity: quantity, notional: notional, fee: fee, wallet: wallet)
        let trade = Trade(
            id: tradeID,
            clientOrderId: request.clientOrderId,
            side: request.side,
            price: price,
            btcQuantity: quantity,
            usdNotional: notional,
            fee: fee,
            executedAt: context.now,
            priceSourceTradeId: request.quote.tradeId,
            usdBalanceAfter: resulting.usd,
            btcBalanceAfter: resulting.btc
        )
        return ExecutionPlan(trade: trade, resultingWallet: resulting)
    }

    private func quantity(for request: OrderRequest, at price: Price) throws(TradingError) -> BTCAmount {
        let raw: Decimal
        switch (request.side, request.input) {
        case let (.buy, .usd(spend)):
            // Spend covers notional and fee: qty × price × (1 + fee) ≤ spend.
            raw = spend.amount / (price.value * (1 + config.feeRate))
        case let (.sell, .usd(proceeds)):
            raw = proceeds.amount / price.value
        case let (_, .btc(amount)):
            raw = amount.value
        }
        guard raw > 0 else { throw .invalidAmount }

        let quantity = rules.roundQuantity(raw)
        guard quantity >= rules.minQuantity, !quantity.isZero else {
            throw .quantityBelowMinimum(minimum: rules.minQuantity)
        }
        guard quantity <= rules.maxQuantity else { throw .quantityAboveMaximum(maximum: rules.maxQuantity) }
        return quantity
    }

    private func settle(
        _ side: OrderSide,
        quantity: BTCAmount,
        notional: Money,
        fee: Money,
        wallet: Wallet
    ) throws(TradingError) -> Wallet {
        switch side {
        case .buy:
            let cost = notional + fee
            guard let resulting = Wallet(usd: wallet.usd - cost, btc: wallet.btc + quantity) else {
                throw .insufficientUSD(required: cost, available: wallet.usd)
            }
            return resulting
        case .sell:
            guard let btc = wallet.btc.subtracting(quantity),
                  let resulting = Wallet(usd: wallet.usd + notional - fee, btc: btc) else {
                throw .insufficientBTC(required: quantity, available: wallet.btc)
            }
            return resulting
        }
    }
}
