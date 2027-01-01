import BudgieCore
import Foundation
import XCTest

final class RegisterTests: XCTestCase {
    private let day = CalendarDay("2001-01-15")!
    private let checking = Account(name: "Fake Checking", kind: .checking)
    private let brokerage = Account(name: "Fake Brokerage", kind: .brokerage)
    private let food = BudgetCategory(name: "Fake Food"), home = BudgetCategory(name: "Fake Home")
    private let investing = BudgetCategory(name: "Fake Investing")
    private var ledger = Ledger()

    override func setUpWithError() throws {
        ledger = try Ledger(accounts: [checking, brokerage], categories: [food, home, investing], transactions: [])
        try ledger.setOpeningBalance(of: checking.id, to: Money(cents: 900), on: CalendarDay("2001-01-01")!)
        try ledger.add(LedgerTransaction(date: day, payee: "Fake Shop", account: checking.id,
                                         splits: [Split(food.id, Money(cents: 20)), Split(home.id, Money(cents: 30))]))
        try ledger.transfer(Money(cents: 100), from: checking.id, to: brokerage.id, category: investing.id,
                            on: CalendarDay("2001-01-20")!, payee: "Fake Transfer")
    }

    func testOneAccountHasARunningBalance() {
        let rows = ledger.register(for: checking.id)
        XCTAssertEqual(rows.map(\.amount.cents), [-100, -50, 900])
        XCTAssertEqual(rows.map { $0.balance?.cents }, [750, 850, 900])
        XCTAssertEqual(rows.first?.balance, ledger.balance(of: checking.id))
        XCTAssertEqual(rows.map(\.detail), ["Transfer: Fake Brokerage · Fake Investing", "Fake Food, Fake Home", "Opening balance"])
    }

    func testAllAccountsShowBothSidesOfATransfer() {
        let rows = ledger.register()
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(Set(rows.map(\.id)).count, 4)
        XCTAssertTrue(rows.allSatisfy { $0.balance == nil })
        XCTAssertEqual(rows.map(\.amount).total(), ledger.netWorth())
        XCTAssertEqual(rows.first { $0.account == "Fake Brokerage" }?.detail, "Transfer: Fake Checking · Fake Investing")
    }

    func testSameDayBalancesFollowTheOrderEntered() throws {
        let start = Date(timeIntervalSince1970: 978_307_200)
        // Added out of order on purpose.
        for (seconds, cents) in [(3.0, 3), (1.0, 1), (2.0, 2)] {
            try ledger.add(LedgerTransaction(date: CalendarDay("2001-01-25")!, payee: "Fake Shop", account: checking.id,
                                             splits: [Split(food.id, Money(cents: cents))], enteredAt: start.addingTimeInterval(seconds)))
        }
        let rows = ledger.register(for: checking.id).prefix(3)
        XCTAssertEqual(rows.map(\.amount.cents), [-3, -2, -1])
        XCTAssertEqual(rows.map { $0.balance?.cents }, [744, 747, 749])
    }

    func testOneAccountsTransactionsKeepTheSameOrder() throws {
        let start = Date(timeIntervalSince1970: 978_307_200)
        // Same day, with entry times that are missing, the same or different, so every part of the order is used.
        for (index, seconds) in [nil, nil, 1.0, 1.0, 2.0, nil].enumerated() {
            let account = index % 2 == 0 ? checking : brokerage
            try ledger.add(LedgerTransaction(date: day, payee: "Fake Shop", account: account.id, splits: [Split(food.id, Money(cents: 5))],
                                             enteredAt: seconds.map(start.addingTimeInterval)))
        }
        let all = ledger.activeTransactions()
        func key(_ entry: LedgerTransaction) -> (CalendarDay, Date, String) { (entry.date, entry.enteredAt ?? .distantPast, entry.id.uuid.uuidString) }
        XCTAssertTrue(zip(all, all.dropFirst()).allSatisfy { key($0) < key($1) })
        for account in [checking, brokerage] {
            XCTAssertEqual(ledger.activeTransactions(for: account.id), all.filter { $0.lines.contains { $0.account == account.id } })
        }
    }

    func testDeletedTransactionsAreLeftOut() throws {
        let shop = ledger.transactions.values.first { $0.payee == "Fake Shop" }!
        try ledger.setDeleted(true, shop.id)
        XCTAssertEqual(ledger.register(for: checking.id).map { $0.balance?.cents }, [800, 900])
    }

    func testRowsDoNotPrintTheirContents() {
        XCTAssertFalse("\(ledger.register())".contains("Fake"))
    }
}
