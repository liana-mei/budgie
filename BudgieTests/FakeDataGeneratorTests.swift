import BudgieCore
import XCTest

final class FakeDataGeneratorTests: XCTestCase {
    private func ledgers() throws -> [Ledger] { try (1...20).map { try FakeDataGenerator(seed: $0).year() } }

    func testSameSeedGivesSameLedger() throws {
        XCTAssertTrue(try FakeDataGenerator(seed: 7).year() == FakeDataGenerator(seed: 7).year())
        XCTAssertFalse(try FakeDataGenerator(seed: 7).year() == FakeDataGenerator(seed: 8).year())
    }

    func testEveryDateAndNameFollowsTheFormat() throws {
        for ledger in try ledgers() {
            XCTAssertTrue(ledger.transactions.values.allSatisfy { $0.date.year == 2001 })
            let builtIn = [BudgetCategory.openingBalance.name, BudgetCategory.marketChange.name]
            let names = ledger.accounts.values.map(\.name) + ledger.categories.values.filter { !$0.isBuiltIn }.map(\.name)
                + ledger.transactions.values.map(\.payee).filter { !builtIn.contains($0) }
            XCTAssertTrue(names.allSatisfy { $0.contains(/\bFake\b/) })
        }
    }

    func testEveryMonthHasEachKindOfEntry() throws {
        for ledger in try ledgers() {
            let all = ledger.activeTransactions()
            for month in 1...12 {
                let entries = all.filter { $0.date.month == month }
                let coffees = entries.filter { $0.payee == "Fake Coffee" }
                XCTAssertEqual(coffees.count, 2)
                XCTAssertEqual(coffees[0].lines, coffees[1].lines)
                XCTAssertEqual(coffees[0].date, coffees[1].date)
                XCTAssertNotEqual(coffees[0].id, coffees[1].id)
                XCTAssertEqual(entries.filter { $0.lines.count == 3 }.count, 1, "One split")
                XCTAssertEqual(entries.filter { $0.lines.allSatisfy { $0.category == nil } }.count, 1, "One card payment")
                XCTAssertEqual(entries.filter { $0.lines.contains { $0.account != nil && $0.category != nil } }.count, 1, "One investment")
                XCTAssertEqual(entries.filter { $0.payee == "Fake Outfitter" && $0.lines[0].amount > .zero }.count, 1, "One refund")
                XCTAssertEqual(entries.filter { $0.lines.contains { $0.category == BudgetCategory.marketChange.id } }.count, 1)
            }
        }
    }

    func testIncomeHasSeveralSources() throws {
        for ledger in try ledgers() {
            let income = ledger.activeTransactions().filter { $0.lines.contains { $0.category.flatMap { ledger.categories[$0]?.kind } == .income } }
            XCTAssertEqual(Dictionary(grouping: income) { ledger.categories[$0.lines[1].category!]!.name }.mapValues(\.count),
                           ["Fake Salary": 24, "Fake Interest": 12, "Fake Bonus": 1, "Fake Other Income": 4])
        }
    }

    /// As Budgie Dev does it, in any month and on any day.
    func testTheYearCanEndOnAnyDay() throws {
        for text in ["2001-01-01", "2001-02-28", "2001-07-25", "2001-12-31"] {
            let today = CalendarDay(text)!, ledger = try FakeDataGenerator(seed: 1).year(through: today), last = BudgetMonth(today)
            XCTAssertEqual(ledger.budgetStart, last.adding(-11))
            XCTAssertEqual(ledger.transactions.values.map(\.date).min(), last.adding(-11).firstDay)
            XCTAssertTrue(ledger.transactions.values.allSatisfy { $0.date <= today })
            XCTAssertEqual(ledger.budget(through: last).count, 12)
            let files = FakeBankFiles.recent(today)
            XCTAssertLessThan(files, last)
            for file in FakeBankFiles.all(in: files) { XCTAssertNoThrow(try BankFile(Data(file.text.utf8)), file.name) }
        }
    }

    func testTheRecentYearAlwaysHasHalfAMonth() throws {
        for (today, last) in [("2001-03-01", "2001-03-15"), ("2001-03-28", "2001-03-28")] {
            let days = try FakeDataGenerator(seed: 1).recentYear(CalendarDay(today)!).transactions.values.map(\.date)
            XCTAssertEqual(days.max(), CalendarDay(last))
            XCTAssertGreaterThan(days.filter { $0 >= CalendarDay("2001-03-01")! }.count, 8)
        }
    }

    func testSizeCanBeChosen() throws {
        let fixed = try FakeDataGenerator(seed: 1).year(purchasesPerMonth: 0).transactions.count
        XCTAssertEqual(try FakeDataGenerator(seed: 1).year(purchasesPerMonth: 100).transactions.count, fixed + 1_200)
    }
}
