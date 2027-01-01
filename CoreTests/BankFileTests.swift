import BudgieCore
import Foundation
import XCTest

final class BankFileTests: XCTestCase {
    private func file(_ lines: [String], _ end: String = "\n") throws -> BankFile { try BankFile(Data(lines.joined(separator: end).utf8)) }

    private func refused(_ expected: BankFile.Problem, _ data: Data, line: UInt = #line) {
        XCTAssertThrowsError(try BankFile(data), line: line) { XCTAssertEqual($0 as? BankFile.Problem, expected, line: line) }
    }

    /// What the guessed layout reads from each row, such as "2001-01-05 -5 Fake Shop".
    private func read(_ file: BankFile, _ kind: Account.Kind = .checking) throws -> [String] {
        try read(file, BankLayout(guessing: file, for: kind), kind)
    }

    private func read(_ file: BankFile, _ layout: BankLayout, _ kind: Account.Kind = .checking) throws -> [String] {
        let account = Account(name: "Fake Account", kind: kind)
        let ledger = try Ledger(accounts: [account], categories: [], transactions: [])
        return try BankImport(file, layout, into: account.id, of: ledger, at: .distantPast) { _ in UUID() }.entries.map { entry in
            guard let date = entry.date, let amount = entry.amount else { return "unreadable" }
            return "\(date.text) \(amount.cents) \(entry.text)" + (entry.outcome == .pending ? " pending" : "")
        }
    }

    func testQuotesCommasAndLineBreaks() throws {
        for end in ["\n", "\r\n", "\r"] {
            let bank = try file(["Date,Description,Amount", "2001-01-05,\"Fake \"\"Big\"\" Shop, Inc\",-5.00", "", "2001-01-06, \"Fake\nTwo Lines\",-6.00", ""], end)
            XCTAssertEqual(bank.headings, ["Date", "Description", "Amount"])
            XCTAssertEqual(bank.rows, [["2001-01-05", "Fake \"Big\" Shop, Inc", "-5.00"], ["2001-01-06", "Fake\nTwo Lines", "-6.00"]])
            XCTAssertEqual(try read(bank), ["2001-01-05 -500 Fake \"Big\" Shop, Inc", "2001-01-06 -600 Fake Two Lines"])
        }
    }

    func testAQuoteInsideAWordIsJustAQuote() throws {
        XCTAssertEqual(try read(file(["Date,Name,Amount", "2001-01-05,Fake 5\" Pipe,-5.00", "2001-01-06,Fake Shop,-6.00"])),
                       ["2001-01-05 -500 Fake 5\" Pipe", "2001-01-06 -600 Fake Shop"])
    }

    func testOtherSeparatorsAndEncodings() throws {
        for separator in [",", ";", "\t"] {
            let text = ["Date", "Description", "Amount"].joined(separator: separator) + "\n" + ["2001-01-05", "Fake Café", "-5.00"].joined(separator: separator)
            for data in [Data(text.utf8), Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8), text.data(using: .windowsCP1252)!,
                         Data([0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!] {
                let bank = try BankFile(data)
                XCTAssertEqual(bank.headings.first, "Date")
                XCTAssertEqual(try read(bank), ["2001-01-05 -500 Fake Café"])
            }
        }
    }

    func testFilesThatCannotBeUsed() {
        refused(.noTransactions, Data())
        refused(.noTransactions, Data("Fake notes, and nothing else".utf8))
        refused(.notText, Data([0x50, 0x4B, 3, 4, 0, 0]))
        refused(.notText, Data("%PDF-1.7".utf8))
        refused(.cutShort, Data("Date,Name,Amount\n2001-01-05,\"Fake Shop,-5.00\n2001-01-06,Fake Shop,-6.00\n".utf8))
        refused(.tooLarge, Data(count: 20_000_001))
        for problem in BankFile.Problem.allCases { XCTAssertFalse(problem.message.isEmpty) }
    }

    func testWhatComesBeforeTheHeadingsIsLeftOut() throws {
        let bank = try file(["Description,,Summary", "Fake opening,,\"1,000.00\"", "", "Date,Description,Amount,Running Bal.",
                             "2001-01-01,Fake opening,,\"1,000.00\"", "2001-01-05,Fake Shop,-5.00,995.00"])
        XCTAssertEqual(bank.headings, ["Date", "Description", "Amount", "Running Bal."])
        XCTAssertEqual(bank.rows.count, 2)
        XCTAssertEqual(try read(bank), ["unreadable", "2001-01-05 -500 Fake Shop"])
    }

    func testATransactionThatCannotBeReadIsNotTakenForAHeading() throws {
        let bank = try file(["Date,Description,Amount", "Soon,Fake Hotel,-9.00", "2001-01-05,Fake Shop,-5.00"])
        XCTAssertEqual(bank.headings, ["Date", "Description", "Amount"])
        XCTAssertEqual(try read(bank), ["unreadable", "2001-01-05 -500 Fake Shop"])
    }

    func testNoHeadings() throws {
        let bank = try file(["\"2001-01-05\",\"-5.00\",\"*\",\"\",\"Fake Shop\"", "\"2001-01-06\",\"7.25\",\"*\",\"\",\"Fake Refund\""])
        XCTAssertEqual(bank.headings, [])
        XCTAssertEqual(bank.title(4), "Column 5")
        XCTAssertEqual(try read(bank), ["2001-01-05 -500 Fake Shop", "2001-01-06 725 Fake Refund"])
    }

    func testAnExtraCommaAtTheEndOfEachRow() throws {
        let bank = try file(["Details,Posting Date,Description,Amount,Type,Balance,Check or Slip #", "DEBIT,2001-01-05,Fake Shop,-5.00,ACH,95.00,,"])
        XCTAssertEqual(bank.headings.count, 7)
        XCTAssertEqual(bank.columnCount, 7)
        XCTAssertEqual(try read(bank), ["2001-01-05 -500 Fake Shop"])
    }

    func testMoneyOutAndMoneyInApart() throws {
        let bank = try file(["Status,Transaction Date,Posted Date,Description,Debit,Credit", "Posted,2001-01-05,2001-01-07,Fake Shop,5.00,",
                             "Posted,2001-01-06,2001-01-07,Fake Refund,0.00,7.25", "Posted,2001-01-06,2001-01-07,Fake Minus,-3.00,",
                             "Pending,2001-01-08,2001-01-08,Fake Hotel,9.00,", "Posted,2001-01-08,2001-01-08,Fake Both,9.00,8.00",
                             "Posted,2001-01-08,2001-01-08,Fake Words,9.00,unknown"])
        let layout = BankLayout(guessing: bank, for: .creditCard)
        XCTAssertTrue(layout.hasTwoAmounts && !layout.isFlipped)
        XCTAssertEqual([layout.status, layout.date, layout.payee, layout.amount, layout.inflow], [0, 1, 3, 4, 5])
        XCTAssertEqual(try read(bank), ["2001-01-05 -500 Fake Shop", "2001-01-06 725 Fake Refund", "2001-01-06 -300 Fake Minus",
                                        "2001-01-08 -900 Fake Hotel pending", "unreadable", "unreadable"])
    }

    func testAMonthWithNoMoneyIn() throws {
        let bank = try file(["Date,Description,Debit,Credit", "2001-01-05,Fake Shop,5.00,", "2001-01-06,Fake Shop,6.00,"])
        for kind in [Account.Kind.checking, .creditCard] {
            XCTAssertEqual(try read(bank, kind), ["2001-01-05 -500 Fake Shop", "2001-01-06 -600 Fake Shop"])
        }
    }

    func testCardsThatShowSpendingAsAPlus() throws {
        let bank = try file(["Date,Description,Amount", "2001-01-05,Fake Shop,5.00", "2001-01-06,Fake Shop,6.00", "2001-01-07,Fake Payment,-11.00"])
        XCTAssertEqual(try read(bank, .creditCard), ["2001-01-05 -500 Fake Shop", "2001-01-06 -600 Fake Shop", "2001-01-07 1100 Fake Payment"])
        XCTAssertFalse(BankLayout(guessing: bank, for: .checking).isFlipped, "Money can come in often")
    }

    func testTheSameLayoutFitsTheNextFile() throws {
        let first = try file(["Date,Name,Amount", "2001-01-05,Fake Shop,-5.00"]), layout = BankLayout(guessing: first, for: .checking)
        XCTAssertTrue(layout.fits(try file(["Date,Name,Amount", "2001-02-05,Fake Other,-9.00"])))
        XCTAssertFalse(layout.fits(try file(["Date,Amount,Name", "2001-02-05,-9.00,Fake Other"])))
        XCTAssertEqual(try JSONDecoder().decode(BankLayout.self, from: JSONEncoder().encode(layout)), layout)
    }

    func testAmountForms() throws {
        for (text, cents) in [("-5.00", -500), ("(5.00)", -500), ("($5.00)", -500), ("5.00-", -500), ("-$5.00", -500), ("+5.00", 500), ("$5", 500), ("\"1,234.50\"", 123_450)] {
            XCTAssertEqual(try read(file(["Date,Name,Amount", "2001-01-05,Fake Shop,\(text)"])), ["2001-01-05 \(cents) Fake Shop"], text)
        }
        for text in ["(-5.00)", "-5.00-", "5.005", "\"1.234,50\"", "9999999999999.00", "five", ""] {
            XCTAssertEqual(try read(file(["Date,Name,Amount", "2001-01-04,Fake Shop,-4.00", "2001-01-05,Fake Shop,\(text)"])).last, "unreadable", text)
        }
    }
}
