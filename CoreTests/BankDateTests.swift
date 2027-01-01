import BudgieCore
import Foundation
import XCTest

/// Dates are written as patterns, such as "M/D/Y", and filled in here.
final class BankDateTests: XCTestCase {
    private func cell(_ pattern: String, _ month: Int = 1, _ day: Int = 5) -> String {
        func two(_ number: Int) -> String { (number < 10 ? "0" : "") + String(number) }
        return [("MM", two(month)), ("DD", two(day)), ("YYYY", "2001"), ("YY", "01"), ("M", String(month)), ("D", String(day))]
            .reduce(pattern) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    private func file(_ dates: [String]) throws -> BankFile {
        try BankFile(Data((["When,Name,Amount"] + dates.map { "\"\($0)\",Fake Shop,-5" }).joined(separator: "\n").utf8))
    }

    /// Nil for a date that can't be read.
    private func read(_ file: BankFile, _ order: BankDate? = nil) throws -> [String?] {
        let account = Account(name: "Fake Account", kind: .checking)
        var layout = BankLayout(guessing: file, for: .checking)
        if let order { layout.dateOrder = order }
        return try BankImport(file, layout, into: account.id, of: Ledger(accounts: [account], categories: [], transactions: []), at: .distantPast) { _ in UUID() }
            .entries.map { $0.date?.text }
    }

    func testForms() throws {
        for pattern in ["M/D/YYYY", "MM/DD/YY", "YYYY-MM-DD", "YYYY/M/D", "YYYYMMDD", "D jan YYYY", "jan D, YYYY", "january D YYYY", "DD-jan-YY",
                        "YYYY-MM-DDT23:59:00Z", "YYYY-MM-DD 10:20:30", "M/D/YYYY 10:20 am"] {
            XCTAssertEqual(try read(file([cell(pattern)])), ["2001-01-05"], pattern)
            XCTAssertEqual(try read(file([cell(pattern).uppercased()])), ["2001-01-05"], pattern)
        }
    }

    func testDaysThatDoNotExist() throws {
        for wrong in [cell("M/D/YYYY", 13, 13), cell("M/D/YYYY", 2, 30), cell("Fake D YYYY"), cell("M/YYYY"), cell("M/D/YYYY1"), cell("M/D")] {
            XCTAssertEqual(try read(file([cell("M/D/YYYY"), wrong])), ["2001-01-05", nil], wrong)
        }
    }

    func testTheOrderIsAskedAboutOnlyWhenTheFileCannotSettleIt() throws {
        func orders(_ dates: [String]) throws -> [BankDate] { try BankLayout.orders(file(dates), date: 0) }
        let slashes = "M/D/YYYY"
        XCTAssertEqual(try orders([cell(slashes), cell(slashes, 2, 6)]), [.monthFirst, .dayFirst])
        XCTAssertEqual(try orders([cell(slashes), cell(slashes, 1, 31)]), [.monthFirst])
        XCTAssertEqual(try orders([cell(slashes), cell(slashes, 31, 1)]), [.dayFirst])
        XCTAssertEqual(try orders([cell("D jan YYYY"), cell("YYYY-MM-DD")]), [.monthFirst])
        XCTAssertEqual(try orders([cell(slashes, 1, 1), cell(slashes, 2, 2)]), [.monthFirst], "The same either way")

        let unclear = try file([cell(slashes), cell(slashes, 2, 6)])
        XCTAssertEqual(try read(unclear), ["2001-01-05", "2001-02-06"])
        XCTAssertEqual(try read(unclear, .dayFirst), ["2001-05-01", "2001-06-02"])
    }
}
