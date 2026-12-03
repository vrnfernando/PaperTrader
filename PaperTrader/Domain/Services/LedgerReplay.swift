import Foundation

/// Recomputes balances by replaying the ledger, oldest first, from the initial wallet.
///
/// Used to recover when the stored wallet fails its integrity check. A buy costs
/// `usdNotional + fee` and adds `btcQuantity`; a sell pays `usdNotional − fee` and removes it,
/// matching `OrderPlanner`.
enum LedgerReplay {
    static func wallet(replaying trades: [Trade], from initial: Wallet) throws(PersistenceError) -> Wallet {
        var wallet = initial
        for trade in trades {
            let next: Wallet?
            switch trade.side {
            case .buy:
                next = Wallet(usd: wallet.usd - trade.usdNotional - trade.fee, btc: wallet.btc + trade.btcQuantity)
            case .sell:
                next = wallet.btc.subtracting(trade.btcQuantity).flatMap {
                    Wallet(usd: wallet.usd + trade.usdNotional - trade.fee, btc: $0)
                }
            }
            guard let next else { throw .inconsistentLedger(tradeId: trade.id) }
            wallet = next
        }
        return wallet
    }
}
