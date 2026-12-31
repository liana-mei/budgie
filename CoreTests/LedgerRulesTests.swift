import Foundation
import XCTest
@testable import BudgieCore

final class LedgerRulesTests: XCTestCase {
    private let day = CalendarDay("2001-01-15")!
    private let checking = Account(name: "Fake Checking", kind: .checking)
    private let savings = Account(name: "Fake Savings", kind: .savings)
    private let brokerage = Account(name: "Fake Brokerage", kind: .brokerage)
    private let loan = Account(name: "Fake Loan", kind: .loan)
    private let food = BudgetCategory(name: "Fake Food")
    private var ledger = Ledger()

    override func setUpWithError() throws {
        ledger = Ledger()
        for account in [checking, savings, brokerage, loan] { try ledger.add(account) }
        try ledger.add(food)
    }

    private func cents(_ n: Int) -> Money { Money(cents: n) }

    private func make(_ lines: Line...) throws -> LedgerTransaction {
        try LedgerTransaction(date: day, payee: "Fake Payee", lines: lines)
    }

    private func refused(_ expected: LedgerError, line: UInt = #line, _ work: () throws -> Void) {
        XCTAssertThrowsError(try work(), line: line) { XCTAssertEqual($0 as? LedgerError, expected, line: line) }
    }

    /// Also checks that a refused change leaves nothing behind.
    private func addRefused(_ expected: LedgerError, line: UInt = #line, _ lines: Line...) {
        refused(expected, line: line) { try ledger.add(LedgerTransaction(date: day, payee: "Fake Payee", lines: lines)) }
        XCTAssertTrue(ledger.transactions.isEmpty, line: line)
    }

    func testUnbalancedCannotBeMadeOrEdited() throws {
        refused(.unbalanced) { _ = try make(.account(checking.id, cents(-500)), .category(food.id, cents(499))) }
        refused(.tooFewLines) { _ = try make(.account(checking.id, .zero)) }
        refused(.tooFewLines) { _ = try LedgerTransaction(date: day, payee: "Fake Payee", account: checking.id, splits: []) }

        var entry = try make(.account(checking.id, cents(-500)), .category(food.id, cents(500)))
        let before = entry.lines
        refused(.unbalanced) { try entry.setLines([.account(checking.id, cents(-500)), .category(food.id, cents(1))]) }
        XCTAssertEqual(entry.lines, before)
    }

    func testHugeAmountsAreRefusedNotCrashes() throws {
        let limit = Money.lineLimit
        XCTAssertNoThrow(try make(.account(checking.id, cents(-limit)), .category(food.id, cents(limit))))
        for huge in [limit + 1, -limit - 1, .max, .min] {
            refused(.amountTooLarge) { _ = try make(.account(checking.id, cents(huge)), .category(food.id, cents(huge))) }
            refused(.amountTooLarge) {
                _ = try LedgerTransaction(date: day, payee: "Fake Payee", account: checking.id, splits: [Split(food.id, cents(huge))])
            }
            refused(.amountTooLarge) { try ledger.transfer(cents(huge), from: checking.id, to: savings.id, on: day, payee: "Fake Payee") }
            refused(.amountTooLarge) { try ledger.setOpeningBalance(of: checking.id, to: cents(huge), on: day) }
            refused(.amountTooLarge) { try ledger.updateBalance(of: brokerage.id, to: cents(huge), on: day) }
        }
    }

    func testOneAccountPerPurchase() {
        addRefused(.oneAccountPerPurchase,
                   .account(checking.id, cents(-300)), .account(savings.id, cents(-200)), .category(food.id, cents(500)))
        addRefused(.oneAccountPerPurchase, .category(food.id, cents(500)), .category(food.id, cents(-500)))
        refused(.repeatedAccount) { _ = try make(.account(checking.id, cents(-500)), .account(checking.id, cents(500))) }
    }

    func testCategoryIsNeededOnlyAtTheEdgeOfTheBudget() throws {
        addRefused(.categoryNeeded, .account(checking.id, cents(-500)), .account(brokerage.id, cents(500)))
        addRefused(.categoryNeeded, .account(brokerage.id, cents(-500)), .account(checking.id, cents(500)))
        addRefused(.categoryNotAllowed, .both(checking.id, food.id, cents(-500)), .both(brokerage.id, food.id, cents(500)))
        addRefused(.categoryNotAllowed, .account(checking.id, cents(-500)), .both(savings.id, food.id, cents(500)))
        addRefused(.categoryNotAllowed, .account(loan.id, cents(500)), .both(brokerage.id, food.id, cents(-500)))
        addRefused(.categoryNotAllowed, .both(brokerage.id, food.id, cents(-500)), .category(food.id, cents(500)))
        refused(.categoryNeeded) { try ledger.transfer(cents(5), from: checking.id, to: loan.id, on: day, payee: "Fake Payee") }
        refused(.categoryNotAllowed) {
            try ledger.transfer(cents(5), from: checking.id, to: savings.id, category: food.id, on: day, payee: "Fake Payee")
        }
        XCTAssertNoThrow(try ledger.transfer(cents(5), from: brokerage.id, to: loan.id, on: day, payee: "Fake Payee"))
    }

    func testBuiltInCategories() throws {
        let opening = BudgetCategory.openingBalance.id, market = BudgetCategory.marketChange.id
        addRefused(.notATrackingAccount, .account(checking.id, cents(5)), .category(market, cents(-5)))
        addRefused(.builtInCategory, .account(checking.id, cents(-5)), .category(opening, cents(4)), .category(food.id, cents(1)))
        addRefused(.builtInCategory, .account(checking.id, cents(-5)), .both(brokerage.id, market, cents(5)))
        for id in [opening, market] {
            refused(.builtInCategory) { try ledger.rename(id, to: "Fake Name") }
            refused(.builtInCategory) { try ledger.setArchived(true, id) }
        }
        XCTAssertNotEqual(opening, market)
        XCTAssertEqual(Ledger().categories.keys.sorted { $0.uuid.uuidString < $1.uuid.uuidString }.map(\.uuid.uuidString),
                       ["B0D61E00-0000-4000-8000-000000000001", "B0D61E00-0000-4000-8000-000000000002"])
    }

    func testUnknownAndRepeatedRecords() throws {
        addRefused(.unknownAccount, .account(.init(), cents(-5)), .category(food.id, cents(5)))
        addRefused(.unknownCategory, .account(checking.id, cents(-5)), .category(.init(), cents(5)))
        refused(.unknownAccount) { try ledger.updateBalance(of: .init(), to: cents(5), on: day) }
        refused(.unknownTransaction) { try ledger.setDeleted(true, .init()) }
        refused(.idAlreadyUsed) { try ledger.add(checking) }
        refused(.idAlreadyUsed) { try ledger.add(food) }
        let entry = try make(.account(checking.id, cents(-5)), .category(food.id, cents(5)))
        refused(.unknownTransaction) { try ledger.update(entry) }
        try ledger.add(entry)
        refused(.idAlreadyUsed) { try ledger.add(entry) }
    }

    func testArchivingKeepsOldTransactionsButTakesNoNewOnes() throws {
        var entry = try make(.account(checking.id, cents(-5)), .category(food.id, cents(5)))
        try ledger.add(entry)
        try ledger.setArchived(true, checking.id)
        try ledger.setArchived(true, food.id)
        XCTAssertEqual(ledger.balance(of: checking.id).cents, -5)

        entry.payee = "Fake Other Payee"
        XCTAssertNoThrow(try ledger.update(entry))
        refused(.archivedAccount) { try ledger.add(make(.account(checking.id, cents(-5)), .category(food.id, cents(5)))) }
        refused(.archivedCategory) { try ledger.add(make(.account(savings.id, cents(-5)), .category(food.id, cents(5)))) }

        try ledger.setArchived(false, food.id)
        XCTAssertNoThrow(try ledger.add(make(.account(savings.id, cents(-5)), .category(food.id, cents(5)))))
    }

    func testDeletingCanBeUndone() throws {
        let entry = try make(.account(checking.id, cents(-5)), .category(food.id, cents(5)))
        try ledger.add(entry)
        try ledger.setDeleted(true, entry.id)
        XCTAssertEqual(ledger.balance(of: checking.id).cents, 0)
        XCTAssertTrue(ledger.activeTransactions().isEmpty)
        try ledger.setDeleted(false, entry.id)
        XCTAssertEqual(ledger.balance(of: checking.id).cents, -5)
    }

    func testSavingAnOlderCopyDoesNotUndelete() throws {
        var copy = try make(.account(checking.id, cents(-5)), .category(food.id, cents(5)))
        try ledger.add(copy)
        try ledger.setDeleted(true, copy.id)
        copy.memo = "Fake memo"
        try ledger.update(copy)
        XCTAssertEqual(ledger.transactions[copy.id]?.isDeleted, true)
        XCTAssertEqual(ledger.transactions[copy.id]?.memo, "Fake memo")
        XCTAssertEqual(ledger.balance(of: checking.id).cents, 0)
    }

    func testSameDayTransactionsKeepTheOrderTheyWereEntered() throws {
        let start = Date(timeIntervalSince1970: 978_307_200)
        var entered: [RecordID<LedgerTransaction>] = []
        for n in 0..<50 {
            let entry = try LedgerTransaction(date: day, payee: "Fake Payee", account: checking.id, splits: [Split(food.id, cents(5))],
                                              enteredAt: start.addingTimeInterval(Double(n) / 1000))
            try ledger.add(entry)
            entered.append(entry.id)
        }
        let imported = try make(.account(checking.id, cents(-5)), .category(food.id, cents(5)))
        try ledger.add(imported)
        let earlier = try LedgerTransaction(date: CalendarDay("2001-01-14")!, payee: "Fake Payee", account: checking.id,
                                            splits: [Split(food.id, cents(5))], enteredAt: start.addingTimeInterval(999))
        try ledger.add(earlier)
        XCTAssertEqual(ledger.activeTransactions().map(\.id), [earlier.id, imported.id] + entered)
    }

    func testBalancesOnADate() throws {
        try ledger.setOpeningBalance(of: brokerage.id, to: cents(100), on: CalendarDay("2001-01-01")!)
        try ledger.updateBalance(of: brokerage.id, to: cents(150), on: CalendarDay("2001-02-01")!)
        XCTAssertEqual(ledger.balance(of: brokerage.id, through: CalendarDay("2000-12-31")!).cents, 0)
        XCTAssertEqual(ledger.balance(of: brokerage.id, through: CalendarDay("2001-01-31")!).cents, 100)
        XCTAssertEqual(ledger.balance(of: brokerage.id, through: CalendarDay("2001-02-01")!).cents, 150)
        XCTAssertEqual(ledger.netWorth().cents, 150)
        try ledger.updateBalance(of: brokerage.id, to: cents(150), on: CalendarDay("2001-03-01")!)
        XCTAssertEqual(ledger.transactions.count, 3, "An unchanged balance is still recorded")
    }

    func testCalendarDays() {
        for text in ["2001-02-28", "2000-02-29", "2001-12-31", "0001-01-01"] {
            XCTAssertEqual(CalendarDay(text)?.text, text)
        }
        for text in ["2001-02-29", "1900-02-29", "2001-04-31", "2001-13-01", "2001-00-10", "2001-1-01", "+001-01-01", "2001-01-01 ", ""] {
            XCTAssertNil(CalendarDay(text), text)
        }
        XCTAssertLessThan(CalendarDay("2001-01-31")!, CalendarDay("2001-02-01")!)
    }

    func testPrintingShowsNothing() throws {
        let entry = try make(.account(checking.id, cents(-98765)), .category(food.id, cents(98765)))
        try ledger.add(entry)
        let values: [Any] = [cents(98765), checking, food, entry, entry.lines, entry.lines[0], Split(food.id, cents(98765)), ledger,
                             Optional(entry) as Any]
        for value in values {
            var dumped = ""
            dump(value, to: &dumped)
            for text in ["\(value)", String(reflecting: value), dumped] {
                XCTAssertFalse(text.contains("98765") || text.contains("Fake"), "A value was printed")
            }
        }
        for error in LedgerError.allCases { XCTAssertFalse(error.message.isEmpty) }
    }
}
