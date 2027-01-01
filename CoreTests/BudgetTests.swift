import XCTest
@testable import BudgieCore

/// The budgeting rules in docs/spec.md.
final class BudgetTests: XCTestCase {
    private let january = BudgetMonth("2001-01")!, february = BudgetMonth("2001-02")!, march = BudgetMonth("2001-03")!
    private let checking = Account(name: "Fake Checking", kind: .checking)
    private let visa = Account(name: "Fake Visa", kind: .creditCard)
    private let amex = Account(name: "Fake Amex", kind: .creditCard)
    private let brokerage = Account(name: "Fake Brokerage", kind: .brokerage)
    private let salary = BudgetCategory(name: "Fake Salary", isIncome: true)
    private let groceries = BudgetCategory(name: "Fake Groceries")
    private let dining = BudgetCategory(name: "Fake Dining")
    private let investing = BudgetCategory(name: "Fake Investing")
    private var ledger = Ledger()

    override func setUpWithError() throws {
        ledger = Ledger()
        for account in [checking, visa, amex, brokerage] { try ledger.add(account) }
        for category in [salary, groceries, dining, investing] { try ledger.add(category) }
        ledger.resetBudget(from: january)
    }

    private func usd(_ dollars: Int) -> Money { Money(cents: dollars * 100) }

    /// Positive is spending.
    private func enter(_ account: Account, _ category: BudgetCategory, _ dollars: Int, _ day: String = "2001-01-10") throws {
        try ledger.add(LedgerTransaction(date: CalendarDay(day)!, payee: "Fake Payee", account: account.id, splits: [Split(category.id, usd(dollars))]))
    }

    private func move(_ dollars: Int, _ from: Account, _ to: Account, _ category: BudgetCategory? = nil, _ day: String = "2001-01-20") throws {
        try ledger.transfer(usd(dollars), from: from.id, to: to.id, category: category?.id, on: CalendarDay(day)!, payee: "Fake Transfer")
    }

    private func assign(_ dollars: Int, _ category: BudgetCategory, _ month: BudgetMonth? = nil) throws {
        try ledger.assign(usd(dollars), to: BudgetSlot(.category(category.id), month ?? january))
    }

    /// The last of the months, after checking that every one adds up.
    private func budget(_ month: BudgetMonth, line: UInt = #line) throws -> BudgetSummary {
        let all = ledger.budget(through: month)
        for summary in all { XCTAssertEqual(ledger.cash(at: summary.month), summary.expectedCash, line: line) }
        return try XCTUnwrap(all.last, line: line)
    }

    func testWorkedMonth() throws {
        try enter(checking, salary, -3000, "2001-01-01")
        try assign(400, groceries)
        try assign(100, dining)
        try assign(500, investing)
        try enter(checking, groceries, 60)
        try enter(visa, groceries, 200)
        try enter(visa, dining, 150)
        try move(500, checking, brokerage, investing)
        try move(250, checking, visa)

        let end = try budget(january)
        XCTAssertEqual(ledger.balance(of: checking.id), usd(2190))
        XCTAssertEqual(end.owed[visa.id], usd(100))
        XCTAssertEqual(end.income, usd(3000))
        XCTAssertEqual(end.readyToAssign, usd(2000))
        XCTAssertEqual(end.categories[groceries.id]?.available, usd(140))
        XCTAssertEqual(end.categories[dining.id]?.available, usd(-50))
        XCTAssertEqual(end.categories[dining.id]?.cardOverspending, usd(50))
        XCTAssertEqual(end.categories[dining.id]?.cashOverspending, .zero)
        XCTAssertEqual(end.categories[investing.id]?.available, .zero)
        XCTAssertEqual(end.cards[visa.id]?.available, usd(50))

        let next = try budget(february)
        XCTAssertEqual(next.categories[dining.id]?.available, .zero)
        XCTAssertEqual(next.categories[groceries.id]?.available, usd(140))
        XCTAssertEqual(next.readyToAssign, usd(2000), "Card overspending isn't taken from it")
        XCTAssertEqual(next.cards[visa.id]?.available, usd(50))
        XCTAssertEqual(next.shortfall(of: visa.id), usd(50))
    }

    func testCashOverspendingComesOutOfNextMonth() throws {
        try enter(checking, salary, -1000, "2001-01-01")
        try assign(100, dining)
        try enter(checking, dining, 130)
        XCTAssertEqual(try budget(january).readyToAssign, usd(900))
        XCTAssertEqual(try budget(january).categories[dining.id]?.cashOverspending, usd(30))
        XCTAssertEqual(try budget(february).readyToAssign, usd(870))
        XCTAssertEqual(try budget(february).categories[dining.id]?.available, .zero)
        XCTAssertEqual(try budget(march).readyToAssign, usd(870), "Only once")
    }

    // MARK: Credit cards

    func testRefundsCashbackAndOldDebt() throws {
        try ledger.setOpeningBalance(of: checking.id, to: usd(1000), on: CalendarDay("2001-01-01")!)
        try ledger.setOpeningBalance(of: visa.id, to: usd(-300), on: CalendarDay("2001-01-01")!)
        XCTAssertEqual(try budget(january).openingCash, usd(1000))
        XCTAssertEqual(try budget(january).income, .zero)
        XCTAssertEqual(try budget(january).readyToAssign, usd(1000))
        XCTAssertEqual(try budget(january).cards[visa.id]?.available, .zero, "Old debt sets nothing aside")
        XCTAssertEqual(try budget(january).shortfall(of: visa.id), usd(300))

        try ledger.assign(usd(300), to: BudgetSlot(.card(visa.id), january))
        XCTAssertEqual(try budget(january).readyToAssign, usd(700))
        XCTAssertEqual(try budget(january).shortfall(of: visa.id), .zero)

        try enter(visa, dining, -40)
        XCTAssertEqual(try budget(january).categories[dining.id]?.available, usd(40))
        XCTAssertEqual(try budget(january).cards[visa.id]?.available, usd(260))

        try enter(visa, salary, -20)
        XCTAssertEqual(try budget(january).income, usd(20))
        XCTAssertEqual(try budget(january).readyToAssign, usd(720))
        XCTAssertEqual(try budget(january).cards[visa.id]?.available, usd(240))
        XCTAssertEqual(try budget(january).shortfall(of: visa.id), .zero)
    }

    func testCashIsCoveredBeforeCards() throws {
        try assign(100, dining)
        try enter(visa, dining, 90)
        try enter(checking, dining, 70)
        let row = try XCTUnwrap(budget(january).categories[dining.id])
        XCTAssertEqual([row.available, row.cardOverspending, row.cashOverspending], [usd(-60), usd(60), .zero])
        XCTAssertEqual(try budget(january).cards[visa.id]?.available, usd(30))

        try enter(checking, dining, 70)
        let worse = try XCTUnwrap(budget(january).categories[dining.id])
        XCTAssertEqual([worse.cardOverspending, worse.cashOverspending], [usd(90), usd(40)])
        XCTAssertEqual(try budget(january).cards[visa.id]?.available, .zero)
    }

    func testCardsShareOverspendingInProportion() throws {
        try assign(100, dining)
        try enter(visa, dining, 300)
        try enter(amex, dining, 100)
        XCTAssertEqual(try budget(january).cards[visa.id]?.available, usd(75))
        XCTAssertEqual(try budget(january).cards[amex.id]?.available, usd(25))

        // Nothing is lost to rounding, or to multiplying very large amounts.
        for (first, second, given) in [(100, 200, 1), (Money.lineLimit, Money.lineLimit - 1, Money.lineLimit / 3)] {
            try setUpWithError()
            for (card, cents) in [(visa, first), (amex, second)] {
                try ledger.add(LedgerTransaction(date: CalendarDay("2001-01-10")!, payee: "Fake Payee", account: card.id, splits: [Split(dining.id, Money(cents: cents))]))
            }
            try ledger.assign(Money(cents: given), to: BudgetSlot(.category(dining.id), january))
            let cards = try budget(january).cards
            XCTAssertEqual([visa, amex].map { cards[$0.id]!.available }.total().cents, given)
            XCTAssertTrue(cards.values.allSatisfy { $0.available >= .zero })
        }
    }

    func testPayingMoreThanWasSetAsideIsCashOverspending() throws {
        try enter(checking, salary, -1000, "2001-01-01")
        try move(200, checking, visa)
        XCTAssertEqual(try budget(january).cards[visa.id]?.cashOverspending, usd(200))
        XCTAssertEqual(try budget(february).cards[visa.id]?.available, .zero)
        XCTAssertEqual(try budget(february).readyToAssign, usd(800))
    }

    // MARK: Tracking accounts

    func testTrackingAccounts() throws {
        try enter(checking, salary, -1000, "2001-01-01")
        try enter(brokerage, dining, 70)
        try enter(brokerage, salary, -90)
        try ledger.updateBalance(of: brokerage.id, to: usd(500), on: CalendarDay("2001-01-15")!)
        XCTAssertEqual(try budget(january).income, usd(1000), "Only money that reaches the budget")
        XCTAssertEqual(try budget(january).categories[dining.id]?.spent, .zero)
        try move(200, brokerage, checking, investing)
        XCTAssertEqual(try budget(january).categories[investing.id]?.available, usd(200))
        XCTAssertEqual(try budget(january).readyToAssign, usd(1000))
    }

    // MARK: When it starts, and other months

    func testStartingAgainCountsTheWholeMonth() throws {
        try enter(checking, salary, -1000, "2001-01-05")
        try enter(checking, dining, 200, "2001-01-31")
        try enter(visa, dining, 50, "2001-01-31")
        try enter(checking, groceries, 300, "2001-02-01")
        try assign(500, groceries)
        try assign(40, groceries, march)
        let before = ledger.transactions

        ledger.resetBudget(from: february)
        XCTAssertEqual(ledger.transactions, before)
        XCTAssertEqual(Set(ledger.assigned.values), [.zero])
        let now = try budget(february)
        XCTAssertEqual(now.readyToAssign, usd(800), "The cash from before the month")
        XCTAssertEqual(now.leftToAssign, usd(800))
        XCTAssertEqual(now.income, .zero)
        XCTAssertEqual(now.categories[groceries.id]?.available, usd(-300), "Overspent until money is assigned")
        XCTAssertEqual(now.categories[dining.id]?.available, .zero, "January is history")
        XCTAssertEqual(now.shortfall(of: visa.id), usd(50), "Still owed")
        XCTAssertEqual(ledger.budget(through: january), [])
        XCTAssertEqual(Ledger().budget(through: january), [])
    }

    func testLaterMonths() throws {
        try enter(checking, salary, -1000, "2001-01-01")
        try enter(checking, salary, -500, "2001-02-01")
        try assign(300, dining, march)
        let now = try budget(january)
        XCTAssertEqual(now.readyToAssign, usd(1000), "Later pay isn't counted yet")
        XCTAssertEqual(now.leftToAssign, usd(700))
        let later = try budget(march)
        XCTAssertEqual([later.readyToAssign, later.leftToAssign], [usd(1200), usd(1200)])
        XCTAssertEqual(later.categories[dining.id]?.available, usd(300))

        // Changing a past month carries forward.
        try assign(100, groceries)
        XCTAssertEqual(try budget(march).readyToAssign, usd(1100))
        XCTAssertEqual(try budget(march).categories[groceries.id]?.carried, usd(100))
        try assign(0, groceries)
        XCTAssertEqual(try budget(march), later)
    }

    func testUncategorizedShowsAsOverspentUntilSorted() throws {
        try enter(checking, salary, -1000, "2001-01-01")
        try assign(100, groceries)
        try enter(checking, .uncategorized, 80)
        XCTAssertEqual(try budget(january).categories[BudgetCategory.uncategorized.id]?.cashOverspending, usd(80))
        XCTAssertEqual(try budget(february).readyToAssign, usd(820))
        let old = try XCTUnwrap(ledger.transactions.values.first { $0.lines.contains { $0.category == BudgetCategory.uncategorized.id } })
        try ledger.update(LedgerTransaction(id: old.id, date: old.date, payee: old.payee, account: checking.id, splits: [Split(groceries.id, usd(80))]))
        XCTAssertEqual(try budget(february).readyToAssign, usd(900))
        XCTAssertEqual(try budget(february).categories[groceries.id]?.available, usd(20))
    }

    func testRefusals() {
        func refused(_ error: LedgerError, _ target: BudgetSlot.Target, _ month: BudgetMonth? = nil, _ amount: Money = Money(cents: 1), line: UInt = #line) {
            let before = ledger
            XCTAssertThrowsError(try ledger.assign(amount, to: BudgetSlot(target, month ?? january)), line: line) { XCTAssertEqual($0 as? LedgerError, error, line: line) }
            XCTAssertEqual(ledger, before, line: line)
        }
        refused(.cannotHoldMoney, .category(salary.id))
        for builtIn in [BudgetCategory.uncategorized, .openingBalance, .marketChange] { refused(.cannotHoldMoney, .category(builtIn.id)) }
        for account in [checking, brokerage] { refused(.cannotHoldMoney, .card(account.id)) }
        refused(.unknownCategory, .category(.init()))
        refused(.unknownAccount, .card(.init()))
        refused(.beforeBudget, .category(dining.id), BudgetMonth("2000-12")!)
        refused(.amountTooLarge, .category(dining.id), nil, Money(cents: Money.lineLimit + 1))
        XCTAssertThrowsError(try Ledger(accounts: [], categories: [dining], transactions: [], assigned: [BudgetSlot(.category(dining.id), january): usd(1)]))
    }

    func testMonths() {
        XCTAssertEqual(BudgetMonth(CalendarDay("2001-12-31")!).text, "2001-12")
        XCTAssertEqual(BudgetMonth("2001-12")!.number + 1, BudgetMonth("2002-01")!.number)
        for bad in ["", "2001", "2001-13", "2001-1", "2001-01-01"] { XCTAssertNil(BudgetMonth(bad), bad) }
    }

    // MARK: The check that must always hold

    func testRandomMonthsAlwaysAddUp() throws {
        var overspentOnCards = 0, overspentCash = 0, months = 0
        for seed in 1...1_000 as ClosedRange<UInt64> {
            var random = SeededNumbers(state: seed &* 0x9E37_79B9_7F4A_7C15)
            var ledger = Ledger()
            let accounts = [Account.Kind.checking, .savings, .creditCard, .creditCard, .creditCard, .brokerage, .loan].map { Account(name: "Fake \($0)", kind: $0) }
            let own = (1...5).map { BudgetCategory(name: "Fake \($0)", isIncome: $0 == 1) }
            for account in accounts { try ledger.add(account) }
            for category in own { try ledger.add(category) }
            func day() -> CalendarDay { CalendarDay(year: 2001, month: .random(in: 1...12, using: &random), day: .random(in: 1...28, using: &random))! }
            func cents(_ range: ClosedRange<Int>) -> Money { Money(cents: .random(in: range, using: &random)) }

            for account in accounts { try ledger.setOpeningBalance(of: account.id, to: cents(-90_000...200_000), on: day()) }
            for _ in 0..<150 {
                let a = accounts.randomElement(using: &random)!, b = accounts.randomElement(using: &random)!, c = accounts.randomElement(using: &random)!
                switch Int.random(in: 0..<10, using: &random) {
                case 0...5:
                    let splits = Int.random(in: 0..<9, using: &random) == 0 ? [Split(BudgetCategory.uncategorized.id, cents(-9_000...20_000))]
                        : (0..<Int.random(in: 1...3, using: &random)).map { _ in Split(own.randomElement(using: &random)!.id, cents(-9_000...20_000)) }
                    try ledger.add(LedgerTransaction(date: day(), payee: "Fake Payee", account: a.id, splits: splits))
                case 6...8 where a.id != b.id:
                    try ledger.transfer(cents(-20_000...60_000), from: a.id, to: b.id, category: a.isInBudget == b.isInBudget ? nil : own.randomElement(using: &random)!.id,
                                        on: day(), payee: "Fake Transfer")
                case 9 where Set([a.id, b.id, c.id]).count == 3:
                    // Between three accounts. The app can't make these, but the ledger allows them.
                    let amounts = [cents(-9_000...9_000), cents(-9_000...9_000)], crosses = Set([a, b, c].map(\.isInBudget)).count == 2
                    let lines = zip([a, b, c], amounts + [-amounts.total()]).map { account, amount -> Line in
                        crosses && !account.isInBudget ? .both(account.id, own.randomElement(using: &random)!.id, amount) : .account(account.id, amount)
                    }
                    try ledger.add(LedgerTransaction(date: day(), payee: "Fake Transfer", lines: lines))
                default:
                    try ledger.setDeleted(true, ledger.transactions.keys.min { $0.uuid.uuidString < $1.uuid.uuidString }!)
                }
            }
            ledger.resetBudget(from: BudgetMonth(day()))
            let start = ledger.budgetStart!.number, last = BudgetMonth("2001-12")!
            for _ in 0..<40 {
                let target: BudgetSlot.Target = Bool.random(using: &random) ? .category(own[.random(in: 1...4, using: &random)].id) : .card(accounts[.random(in: 2...4, using: &random)].id)
                try ledger.assign(cents(-5_000...30_000), to: BudgetSlot(target, BudgetMonth(number: .random(in: start...last.number, using: &random))))
            }

            let all = ledger.budget(through: last)
            XCTAssertEqual(all.map(\.month.number), Array(start...last.number))
            for summary in all {
                XCTAssertEqual(ledger.cash(at: summary.month), summary.expectedCash, "Seed \(seed), \(summary.month.text)")
                let balances = ledger.balances(through: summary.month.lastTestDay)
                for (card, owed) in summary.owed { XCTAssertEqual(owed, -(balances[card] ?? .zero)) }
                for row in summary.categories.values {
                    XCTAssertEqual(row.cardOverspending + row.cashOverspending, max(.zero, -row.available))
                    XCTAssertGreaterThanOrEqual(row.cardOverspending, .zero)
                    if row.cardOverspending > .zero { overspentOnCards += 1 }
                    if row.cashOverspending > .zero { overspentCash += 1 }
                }
                // Asking for fewer months gives the same answer.
                if seed <= 20 { XCTAssertEqual(ledger.budget(through: summary.month).last, summary) }
            }
            months += all.count
        }
        XCTAssertGreaterThan(months, 5_000)
        XCTAssertGreaterThan(min(overspentOnCards, overspentCash), 500, "The random months reach the hard cases")
    }
}

private struct SeededNumbers: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
}

extension BudgetMonth {
    /// Tests use no later day than this.
    fileprivate var lastTestDay: CalendarDay { CalendarDay(text + "-28")! }
}

extension Ledger {
    fileprivate func cash(at month: BudgetMonth) -> Money {
        balances(through: month.lastTestDay).filter { accounts[$0.key]?.kind.group == .cash }.map(\.value).total()
    }
}

extension BudgetSummary {
    fileprivate var expectedCash: Money {
        readyToAssign + categories.values.map { $0.available + $0.cardOverspending }.total() + cards.values.map(\.available).total()
    }
}
