import XCTest
@testable import BudgieCore

/// What the charts add up. Their totals must equal the ledger's.
final class ChartTests: XCTestCase {
    private let january = BudgetMonth("2001-01")!, february = BudgetMonth("2001-02")!
    private let checking = Account(name: "Fake Checking", kind: .checking)
    private let brokerage = Account(name: "Fake Brokerage", kind: .brokerage)
    private let salary = BudgetCategory(name: "Fake Salary", isIncome: true)
    private let clothing = BudgetCategory(name: "Fake Clothing")
    private let investing = BudgetCategory(name: "Fake Investing")
    private var ledger = Ledger()

    override func setUpWithError() throws {
        ledger = Ledger()
        for account in [checking, brokerage] { try ledger.add(account) }
        for category in [salary, clothing, investing] { try ledger.add(category) }
    }

    @discardableResult
    private func enter(_ account: Account, _ category: BudgetCategory, _ cents: Int, _ day: String) throws -> RecordID<LedgerTransaction> {
        let entry = try LedgerTransaction(date: CalendarDay(day)!, payee: "Fake Payee", account: account.id, splits: [Split(category.id, Money(cents: cents))])
        try ledger.add(entry)
        return entry.id
    }

    func testEachChartCountsOnlyItsOwnLines() throws {
        try ledger.setOpeningBalance(of: checking.id, to: Money(cents: 90_000), on: CalendarDay("2001-01-01")!)
        try ledger.updateBalance(of: brokerage.id, to: Money(cents: 7_000), on: CalendarDay("2001-01-31")!)
        let pay = try enter(checking, salary, -50_000, "2001-01-02")
        let shirt = try enter(checking, clothing, 4_000, "2001-01-31")
        // The Budget screen leaves this out, but it was still spent.
        let fee = try enter(brokerage, clothing, 300, "2001-02-01")
        let refund = try enter(checking, clothing, -1_000, "2001-02-28")
        let move = try ledger.transfer(Money(cents: 20_000), from: checking.id, to: brokerage.id, category: investing.id, on: CalendarDay("2001-02-03")!,
                                       payee: "Fake Transfer").id
        let gone = try enter(checking, clothing, 9_900, "2001-01-05")
        try ledger.setDeleted(true, gone)

        let spent = [january: [clothing.id: Money(cents: 4_000)], february: [clothing.id: Money(cents: -700)]]
        XCTAssertEqual(ledger.chartTotals(.spending), spent)
        XCTAssertEqual(ledger.chartTotals(.spendingAndMoves)[february], [clothing.id: Money(cents: -700), investing.id: Money(cents: 20_000)])
        XCTAssertEqual(ledger.chartTotals(.income), [january: [salary.id: Money(cents: 50_000)]])

        let all: Set = [salary.id, clothing.id, investing.id]
        XCTAssertEqual(ledger.charted(.spending, in: all, during: january...february), [shirt, fee, refund])
        XCTAssertEqual(ledger.charted(.spending, in: [clothing.id], during: february...february), [fee, refund])
        XCTAssertEqual(ledger.charted(.spendingAndMoves, in: [investing.id], during: january...february), [move])
        XCTAssertEqual(ledger.charted(.income, in: all, during: january...january), [pay])
    }

    /// Everything that changed net worth is in one of the two charts, except opening balances and market change.
    func testTotalsEqualTheLedgers() throws {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<20 {
            ledger = Ledger()
            let accounts = Account.Kind.allCases.map { Account(name: "Fake \($0)", kind: $0) }
            let categories = (1...6).map { BudgetCategory(name: "Fake \($0)", isIncome: $0 < 3) }
            for account in accounts { try ledger.add(account) }
            for category in categories { try ledger.add(category) }
            var apart = Money.zero
            for account in accounts {
                let held = Money(cents: .random(in: -90_000...90_000, using: &random))
                try ledger.setOpeningBalance(of: account.id, to: held, on: CalendarDay("2001-01-01")!)
                apart += held
            }
            for _ in 0..<300 {
                let day = CalendarDay(year: 2001, month: .random(in: 1...12, using: &random), day: .random(in: 1...28, using: &random))!
                let from = accounts.randomElement(using: &random)!, to = accounts.randomElement(using: &random)!
                let any = categories.randomElement(using: &random)!
                if from.id != to.id, Bool.random(using: &random) {
                    try ledger.transfer(Money(cents: .random(in: 1...50_000, using: &random)), from: from.id, to: to.id,
                                        category: from.isInBudget == to.isInBudget ? nil : any.id, on: day, payee: "Fake Transfer")
                } else {
                    try enter(from, any, .random(in: -9_000...9_000, using: &random), day.text)
                }
            }
            func total(_ scope: ChartScope) -> Money { ledger.chartTotals(scope).values.flatMap(\.values).total() }
            XCTAssertEqual(total(.income) - total(.spending), ledger.netWorth() - apart)
        }
    }
}
