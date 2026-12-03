import XCTest
@testable import PaperTrader

final class LedgerReplayTests: XCTestCase {
    func testReplaysBuysAndSellsWithFees() throws {
        let trades = [
            try TestData.trade(.buy, quantity: "0.1", at: "50000", fee: "5", secondsAfterReference: 0),
            try TestData.trade(.buy, quantity: "0.05", at: "60000", secondsAfterReference: 1),
            try TestData.trade(.sell, quantity: "0.12", at: "55000", fee: "6.6", secondsAfterReference: 2)
        ]
        let wallet = try LedgerReplay.wallet(replaying: trades, from: .initial)

        // 10000 − 5005 − 3000 + 6600 − 6.6
        XCTAssertEqual(wallet.usd, try usd("8588.4"))
        XCTAssertEqual(wallet.btc, try btc("0.03"))
    }

    func testEmptyLedgerIsTheInitialWallet() throws {
        XCTAssertEqual(try LedgerReplay.wallet(replaying: [], from: .initial), .initial)
    }

    func testOverspendingLedgerIsInconsistent() throws {
        let trade = try TestData.trade(.buy, quantity: "1", at: "20000", secondsAfterReference: 0)
        XCTAssertThrowsError(try LedgerReplay.wallet(replaying: [trade], from: .initial)) {
            XCTAssertEqual($0 as? PersistenceError, .inconsistentLedger(tradeId: trade.id))
        }
    }

    func testSellingMoreThanHeldIsInconsistent() throws {
        let trade = try TestData.trade(.sell, quantity: "0.1", at: "50000", secondsAfterReference: 0)
        XCTAssertThrowsError(try LedgerReplay.wallet(replaying: [trade], from: .initial)) {
            XCTAssertEqual($0 as? PersistenceError, .inconsistentLedger(tradeId: trade.id))
        }
    }
}
