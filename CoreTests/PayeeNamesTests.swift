import BudgieCore
import Foundation
import XCTest

final class PayeeNamesTests: XCTestCase {
    func testCleaning() {
        let names = [
            ("SQ *FAKE CUP 0423", "Fake Cup"),
            ("TST* FAKE NOODLE BAR", "Fake Noodle Bar"),
            ("POS DEBIT FAKE GROCER #1204", "Fake Grocer"),
            ("PURCHASE AUTHORIZED ON 01/05 FAKE SHOP", "Fake Shop"),
            ("PAYPAL *FAKE-BOOKS", "Fake-Books"),
            ("Fake Mktp US*2K4AB1", "Fake Mktp US"),
            ("FAKE WATER CO 12345-678", "Fake Water Co"),
            ("fake  diner", "Fake Diner"),
            ("FAKE BBQ", "Fake BBQ"),
            ("Fake iShop", "Fake iShop"),
            ("CHECK FAKE SHOP 1234", "Check Fake Shop"),
            ("FAKE GYM 24/7", "Fake Gym 24/7"),
            ("FAKE ROUTE 66", "Fake Route 66"),
            // Starts like a bank's word, but isn't one.
            ("POSH FAKE SHOP", "Posh Fake Shop"),
            ("1800FAKES", "1800fakes"),
            // Nothing readable would be left, so it stays.
            ("SQ *0423", "SQ *0423"),
            ("000123", "000123"),
            ("", ""),
        ]
        for (original, clean) in names {
            XCTAssertEqual(PayeeText.clean(original), clean)
            XCTAssertEqual(PayeeText.clean(clean), clean, "Cleaning twice changes nothing more")
        }
    }

    func testOnlyChecksKeepTheirNumber() {
        let number = 1234
        for (kind, clean) in [("CHECK", "Check"), ("CHECK NO", "Check No"), ("CHECK PAID", "Check Paid"), ("CHECK NUMBER", "Check Number"), ("E-CHECK", "E-Check")] {
            XCTAssertEqual(PayeeText.clean("\(kind) \(number)"), "\(clean) \(number)")
        }
        XCTAssertEqual(PayeeText.clean("CHECK #\(number)"), "Check #\(number)")
        XCTAssertEqual(PayeeText.clean("ATM WITHDRAWAL \(number)"), "ATM Withdrawal")
    }

    /// Names are neither learned from these nor given to them.
    func testKindsOfPayment() {
        for kind in ["CHECK", "Check #", "CHECK NO", "CHECK NUMBER", "CHECK PAID", "E-CHECK", "ATM WITHDRAWAL", "MOBILE DEPOSIT", "VENMO PAYMENT",
                     "ONLINE TRANSFER TO CHECKING", "TRANSFER FROM SAVINGS ACCOUNT"] {
            XCTAssertTrue(PayeeText.isOnlyAKind(kind), kind)
        }
        for name in ["Fake Check Shop", "VENMO PAYMENT FAKE FRIEND", "PAYPAL *FAKE-BOOKS", "", "#"] { XCTAssertFalse(PayeeText.isOnlyAKind(name), name) }
    }

    // MARK: In a ledger

    private let key = Data(repeating: 7, count: 32), card = Account(name: "Fake Card", kind: .creditCard)
    private var ledger = Ledger()

    override func setUpWithError() throws { ledger = try Ledger(accounts: [card], categories: [], transactions: []) }

    private typealias Row = (date: String, payee: String, cents: Int, isPending: Bool)

    private func plan(_ rows: [Row]) throws -> BankImport {
        let lines = rows.map { "\($0.isPending ? "Pending" : "Posted"),\($0.date),\($0.payee),\(Money(cents: $0.cents).plain)" }
        let file = try BankFile(Data((["Status,Date,Payee,Amount"] + lines).joined(separator: "\n").utf8))
        return try BankImport(file, BankLayout(guessing: file, for: nil), named: "Fake.csv", into: card.id, of: ledger, at: .distantPast) { text in
            var hash: (UInt64, UInt64) = (14_695_981_039_346_656_037, 7)
            for byte in text.utf8 { hash = ((hash.0 ^ UInt64(byte)) &* 1_099_511_628_211, (hash.1 &+ UInt64(byte)) &* 6_364_136_223_846_793_005) }
            return withUnsafeBytes(of: hash) { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        }
    }

    private func add(_ rows: [Row]) throws { try ledger.add(plan(rows), key: key) }

    private func rename(_ old: String, to new: String) throws {
        var entry = try XCTUnwrap(ledger.transactions.values.first { $0.payee == old })
        entry.payee = new
        try ledger.update(entry)
    }

    private var payees: [String] { ledger.register(for: card.id).map(\.payee) }

    func testImportsAreCleanedAndTheOriginalIsKept() throws {
        let new = try plan([("2001-01-05", "SQ *FAKE CUP 0423", -500, false)])
        XCTAssertEqual(new.entries.map(\.text), ["Fake Cup"])
        XCTAssertEqual(new.entries.map(\.original), ["SQ *FAKE CUP 0423"])
        try ledger.add(new, key: key)
        XCTAssertEqual(payees, ["Fake Cup"])
        XCTAssertEqual(ledger.bankRows.values.map(\.payee), ["SQ *FAKE CUP 0423"])
    }

    func testARenameIsUsedNextTime() throws {
        try add([("2001-01-05", "SQ *FAKE CUP 0423", -500, false)])
        try rename("Fake Cup", to: "Fake Coffee House")
        try add([("2001-01-09", "SQ *FAKE CUP 0999", -600, false), ("2001-01-10", "Fake Other", -700, false)])
        XCTAssertEqual(payees, ["Fake Other", "Fake Coffee House", "Fake Coffee House"])
        // A file with nothing new doesn't undo it.
        XCTAssertTrue(try plan([("2001-01-05", "SQ *FAKE CUP 0423", -500, false)]).isEmpty)
    }

    private func rename(on date: String, to new: String) throws {
        var entry = try XCTUnwrap(ledger.transactions.values.first { $0.date.text == date })
        entry.payee = new
        try ledger.update(entry)
    }

    func testANameChangedBackStays() throws {
        try add([("2001-01-05", "SQ *FAKE CUP 1111", -500, false)])
        try rename(on: "2001-01-05", to: "Fake Treat")
        try add([("2001-01-06", "SQ *FAKE CUP 2222", -500, false)])
        XCTAssertEqual(payees, ["Fake Treat", "Fake Treat"])
        try rename(on: "2001-01-06", to: "Fake Cup")
        try ledger.apply(PayeeCleanup(ledger))
        XCTAssertEqual(payees, ["Fake Cup", "Fake Treat"])
        XCTAssertEqual(PayeeNames(ledger).name(for: "SQ *FAKE CUP 3333"), "Fake Cup")
    }

    func testAnAutomaticNameIsNotARename() throws {
        try add([("2001-01-05", "SQ *FAKE CUP 1111", -500, false)])
        try rename(on: "2001-01-05", to: "Fake Wrong")
        try add([("2001-01-06", "SQ *FAKE CUP 2222", -500, false)])
        try rename(on: "2001-01-05", to: "Fake Right")
        XCTAssertEqual(PayeeNames(ledger).name(for: "SQ *FAKE CUP 3333"), "Fake Right")
        try ledger.apply(PayeeCleanup(ledger))
        XCTAssertEqual(payees, ["Fake Right", "Fake Right"])
    }

    func testARenamedPendingOneKeepsItsNameForGood() throws {
        try add([("2001-01-05", "SQ *FAKE INN", -500, true)])
        try rename(on: "2001-01-05", to: "Fake Holiday")
        try add([("2001-01-06", "SQ *FAKE INN", -500, false)])
        XCTAssertEqual(PayeeCleanup(ledger).count, 0)
        try add([("2001-01-09", "SQ *FAKE INN", -700, false)])
        XCTAssertEqual(payees, ["Fake Holiday", "Fake Holiday"])
        // An older file that still lists one as pending changes nothing either.
        try setUpWithError()
        try add([("2001-01-06", "SQ *FAKE INN", -500, false)])
        try rename(on: "2001-01-06", to: "Fake Holiday")
        try add([("2001-01-05", "SQ *FAKE INN", -500, true)])
        XCTAssertEqual(payees, ["Fake Holiday"])
        XCTAssertEqual(PayeeCleanup(ledger).count, 0)
        XCTAssertEqual(PayeeNames(ledger).name(for: "SQ *FAKE INN"), "Fake Holiday")
    }

    func testTheNewestRenameWins() throws {
        try add([("2001-01-05", "FAKE CUP", -500, false), ("2001-01-08", "FAKE CUP", -500, false)])
        for (date, name) in [("2001-01-08", "Fake Newer"), ("2001-01-05", "Fake Older")] {
            var entry = try XCTUnwrap(ledger.transactions.values.first { $0.date.text == date })
            entry.payee = name
            try ledger.update(entry)
        }
        XCTAssertEqual(PayeeNames(ledger).name(for: "FAKE CUP"), "Fake Newer")
    }

    func testASettledPayeeIsCleanedUnlessYouRenamedIt() throws {
        try add([("2001-01-05", "SQ *FAKE INN", -500, true), ("2001-01-05", "SQ *FAKE SPA", -900, true)])
        try rename("Fake Spa", to: "Fake Treat")
        try add([("2001-01-06", "SQ *FAKE INN SPRINGFIELD", -500, false), ("2001-01-06", "SQ *FAKE SPA SPRINGFIELD", -900, false)])
        XCTAssertEqual(Set(payees), ["Fake Inn Springfield", "Fake Treat"])
        XCTAssertEqual(ledger.transactions.count, 2)
    }

    func testCleaningUpEarlierImports() throws {
        try add([("2001-01-05", "SQ *FAKE CUP 0423", -500, false), ("2001-01-06", "SQ *FAKE BAR 0423", -500, false)])
        // As they were before imports cleaned anything.
        let rows = ledger.bankRows.values.map {
            BankRow(id: $0.id, account: $0.account, transaction: $0.transaction, date: $0.date, payee: $0.payee, amount: $0.amount, isPending: false,
                    cells: $0.cells, importedAt: $0.importedAt)
        }
        let entries = try ledger.transactions.values.map { entry in
            var old = entry
            old.payee = try XCTUnwrap(rows.first { $0.transaction == entry.id }?.payee)
            return old
        }
        ledger = try Ledger(accounts: [card], categories: [], transactions: entries, bankRows: rows, importKey: key)
        try rename("SQ *FAKE BAR 0423", to: "Fake Pub")
        let before = ledger, cleanup = PayeeCleanup(ledger)
        XCTAssertEqual(cleanup.count, 1)
        try ledger.apply(cleanup)
        XCTAssertEqual(payees, ["Fake Pub", "Fake Cup"])
        XCTAssertEqual(PayeeCleanup(ledger).count, 0)
        XCTAssertEqual(PayeeNames(ledger).name(for: "SQ *FAKE CUP 1"), "Fake Cup 1", "A cleaned name isn't a rename")
        try ledger.undo(cleanup)
        XCTAssertTrue(ledger == before)
    }

    func testTheSourceShowsEverythingTheBankSaid() throws {
        try add([("2001-01-05", "SQ *FAKE INN", -500, true)])
        try add([("2001-01-06", "SQ *FAKE INN SPRINGFIELD", -500, false)])
        let id = try XCTUnwrap(ledger.transactions.keys.first), source = try XCTUnwrap(ledger.source(of: id))
        XCTAssertEqual(source.records.map(\.row.isPending), [false, true])
        XCTAssertEqual(source.records.compactMap(\.file?.name), ["Fake.csv", "Fake.csv"])
        XCTAssertEqual(source.records[0].cells.map(\.title), ["Status", "Date", "Payee", "Amount"])
        XCTAssertEqual(source.records[0].cells.map(\.text), ["Posted", "2001-01-06", "SQ *FAKE INN SPRINGFIELD", "-5.00"])
        XCTAssertTrue(ledger.register(for: card.id).allSatisfy(\.isImported))
        try ledger.setDeleted(true, id)
        XCTAssertNil(ledger.source(of: id))
    }

    func testASourceWithoutAFileOrHeadings() throws {
        let entry = try LedgerTransaction(date: CalendarDay("2001-01-05")!, payee: "Fake Shop", account: card.id,
                                          splits: [Split(BudgetCategory.uncategorized.id, Money(cents: 5))], enteredAt: .distantPast)
        try ledger.add(entry)
        XCTAssertEqual(ledger.source(of: entry.id)?.records.count, 0)
        XCTAssertNotNil(ledger.source(of: entry.id)?.enteredAt)
        let row = BankRow(id: .init(), account: card.id, transaction: entry.id, date: entry.date, payee: "Fake Shop", amount: Money(cents: -5), isPending: false,
                          cells: ["2001-01-05", "", "Fake Shop"], importedAt: .distantPast)
        let old = try Ledger(accounts: [card], categories: [], transactions: [entry], bankRows: [row], importKey: key)
        let record = try XCTUnwrap(old.source(of: entry.id)?.records.first)
        XCTAssertNil(record.file)
        XCTAssertEqual(record.cells.map(\.title), ["Column 1", "Column 3"])
    }
}
