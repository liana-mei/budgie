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

    func testSizeCanBeChosen() throws {
        let fixed = try FakeDataGenerator(seed: 1).year(purchasesPerMonth: 0).transactions.count
        XCTAssertEqual(try FakeDataGenerator(seed: 1).year(purchasesPerMonth: 100).transactions.count, fixed + 1_200)
    }
}
