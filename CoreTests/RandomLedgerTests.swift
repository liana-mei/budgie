import XCTest
@testable import BudgieCore

/// Thousands of random changes, checked against a separate running total.
final class RandomLedgerTests: XCTestCase {
    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return state
        }
    }

    func testEveryTransactionBalancesAndTotalsAgree() throws {
        for seed in 1...20 as ClosedRange<UInt64> {
            var random = Random(state: seed &* 0x9E37_79B9_7F4A_7C15)
            var ledger = Ledger()
            let accounts = Account.Kind.allCases.map { Account(name: "Fake \($0)", kind: $0) }
            let categories = (1...5).map { BudgetCategory(name: "Fake \($0)", isIncome: $0 == 1) }
            for account in accounts { try ledger.add(account) }
            for category in categories { try ledger.add(category) }
            var expected = [Int](repeating: 0, count: accounts.count)
            var added: [LedgerTransaction] = []

            for _ in 0..<500 {
                let day = CalendarDay(year: 2001, month: .random(in: 1...12, using: &random), day: .random(in: 1...28, using: &random))!
                let a = Int.random(in: accounts.indices, using: &random), b = Int.random(in: accounts.indices, using: &random)
                let amount = Int.random(in: -50_000...50_000, using: &random)
                switch Int.random(in: 0..<3, using: &random) {
                case 0:
                    let splits = (0..<Int.random(in: 1...4, using: &random)).map { _ in
                        Split(categories.randomElement(using: &random)!.id, Money(cents: .random(in: -9_000...9_000, using: &random)))
                    }
                    let entry = try LedgerTransaction(date: day, payee: "Fake Payee", account: accounts[a].id, splits: splits)
                    try ledger.add(entry)
                    added.append(entry)
                    expected[a] -= splits.reduce(0) { $0 + $1.amount.cents }
                case 1 where a != b:
                    let crosses = accounts[a].isInBudget != accounts[b].isInBudget
                    added.append(try ledger.transfer(
                        Money(cents: amount), from: accounts[a].id, to: accounts[b].id,
                        category: crosses ? categories.randomElement(using: &random)!.id : nil, on: day, payee: "Fake Payee"))
                    expected[a] -= amount
                    expected[b] += amount
                default:
                    guard let old = added.randomElement(using: &random), let now = ledger.transactions[old.id] else { continue }
                    try ledger.setDeleted(!now.isDeleted, old.id)
                    for line in old.lines {
                        guard let i = accounts.firstIndex(where: { $0.id == line.account }) else { continue }
                        expected[i] += now.isDeleted ? line.amount.cents : -line.amount.cents
                    }
                }
            }

            XCTAssertGreaterThan(added.count, 250)
            XCTAssertTrue(ledger.transactions.values.allSatisfy { $0.lines.map(\.amount.cents).reduce(0, +) == 0 })
            XCTAssertEqual(accounts.map { ledger.balance(of: $0.id).cents }, expected)
            XCTAssertEqual(ledger.netWorth().cents, expected.reduce(0, +))

            // Money that isn't in an account came from, or went to, a category.
            let categoryOnly = ledger.activeTransactions().flatMap(\.lines).filter { $0.account == nil }.map(\.amount).total()
            XCTAssertEqual(ledger.netWorth().cents, -categoryOnly.cents)
        }
    }
}
