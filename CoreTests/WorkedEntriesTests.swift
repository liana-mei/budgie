import XCTest
@testable import BudgieCore

/// The table of worked entries in docs/spec.md, one test per row.
final class WorkedEntriesTests: XCTestCase {
    private let day = CalendarDay("2001-01-15")!
    private let checking = Account(name: "Fake Checking", kind: .checking)
    private let visa = Account(name: "Fake Visa", kind: .creditCard)
    private let brokerage = Account(name: "Fake Brokerage", kind: .brokerage)
    private let salary = BudgetCategory(name: "Fake Salary", isIncome: true)
    private let groceries = BudgetCategory(name: "Fake Groceries")
    private let household = BudgetCategory(name: "Fake Household")
    private let clothing = BudgetCategory(name: "Fake Clothing")
    private let investing = BudgetCategory(name: "Fake Investing")
    private var ledger = Ledger()

    override func setUpWithError() throws {
        ledger = Ledger()
        for account in [checking, visa, brokerage] { try ledger.add(account) }
        for category in [salary, groceries, household, clothing, investing] { try ledger.add(category) }
    }

    private func usd(_ dollars: Int) -> Money { Money(cents: dollars * 100) }

    private func balances() -> [Int] {
        [checking, visa, brokerage].map { ledger.balance(of: $0.id).cents / 100 }
    }

    private func enter(_ account: Account, _ splits: [Split]) throws {
        try ledger.add(LedgerTransaction(date: day, payee: "Fake Payee", account: account.id, splits: splits))
    }

    func testPaycheck() throws {
        try enter(checking, [Split(salary.id, usd(-3000))])
        XCTAssertEqual(balances(), [3000, 0, 0])
    }

    func testSplitPurchaseOnACard() throws {
        try enter(visa, [Split(groceries.id, usd(90)), Split(household.id, usd(30))])
        XCTAssertEqual(balances(), [0, -120, 0])
        XCTAssertEqual(ledger.activeTransactions()[0].lines.map(\.amount.cents), [-12000, 9000, 3000])
    }

    func testCardPayment() throws {
        try ledger.transfer(usd(250), from: checking.id, to: visa.id, on: day, payee: "Fake Payment")
        XCTAssertEqual(balances(), [-250, 250, 0])
        XCTAssertEqual(ledger.netWorth().cents, 0)
    }

    func testInvesting() throws {
        let entry = try ledger.transfer(usd(500), from: checking.id, to: brokerage.id, category: investing.id,
                                        on: day, payee: "Fake Transfer")
        XCTAssertEqual(entry.lines, [.account(checking.id, usd(-500)), .both(brokerage.id, investing.id, usd(500))])
        XCTAssertEqual(balances(), [-500, 0, 500])
        XCTAssertEqual(ledger.netWorth().cents, 0)
    }

    func testTakingInvestedMoneyBack() throws {
        let entry = try ledger.transfer(usd(200), from: brokerage.id, to: checking.id, category: investing.id,
                                        on: day, payee: "Fake Transfer")
        XCTAssertEqual(entry.lines, [.both(brokerage.id, investing.id, usd(-200)), .account(checking.id, usd(200))])
    }

    func testBrokerageRises() throws {
        try ledger.setOpeningBalance(of: brokerage.id, to: usd(500), on: day)
        let entry = try ledger.updateBalance(of: brokerage.id, to: usd(580), on: day)
        XCTAssertEqual(entry.lines, [.account(brokerage.id, usd(80)), .category(BudgetCategory.marketChange.id, usd(-80))])
        XCTAssertEqual(balances(), [0, 0, 580])
    }

    func testRefundOnACard() throws {
        try enter(visa, [Split(clothing.id, usd(-40))])
        XCTAssertEqual(balances(), [0, 40, 0])
    }

    func testOpeningBalances() throws {
        try ledger.setOpeningBalance(of: checking.id, to: usd(1000), on: day)
        try ledger.setOpeningBalance(of: visa.id, to: usd(-300), on: day)
        XCTAssertEqual(balances(), [1000, -300, 0])
        XCTAssertEqual(ledger.netWorth().cents, 70_000)
        XCTAssertEqual(ledger.categories[BudgetCategory.openingBalance.id]?.kind, .openingBalance)
    }
}
