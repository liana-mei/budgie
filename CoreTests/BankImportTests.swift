import BudgieCore
import Foundation
import XCTest

final class BankImportTests: XCTestCase {
    private typealias Row = (date: String, payee: String, cents: Int, isPending: Bool)

    private let key = Data(repeating: 7, count: 32), now = Date(timeIntervalSince1970: 978_307_200)
    private let card = Account(name: "Fake Card", kind: .creditCard), checking = Account(name: "Fake Checking", kind: .checking)
    private let food = BudgetCategory(name: "Fake Food")
    private var ledger = Ledger()

    override func setUpWithError() throws { ledger = try Ledger(accounts: [card, checking], categories: [food], transactions: []) }

    /// The same text always gives the same ID, as the real one does. The real one is secret too, and is tested with saving.
    private static func id(_ text: String) -> UUID {
        var hash: (UInt64, UInt64) = (14_695_981_039_346_656_037, 1_099_511_628_211)
        for byte in text.utf8 {
            hash.0 = (hash.0 ^ UInt64(byte)) &* 1_099_511_628_211
            hash.1 = (hash.1 &+ UInt64(byte)) &* 6_364_136_223_846_793_005
        }
        return withUnsafeBytes(of: hash) { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    private func plan(_ rows: [Row], into account: Account? = nil) throws -> BankImport {
        let text = (["Status,Date,Payee,Amount"] + rows.map { "\($0.isPending ? "Pending" : "Posted"),\($0.date),\($0.payee),\(Money(cents: $0.cents).plain)" })
        let file = try BankFile(Data(text.joined(separator: "\n").utf8))
        return try BankImport(file, BankLayout(guessing: file, for: .checking), into: (account ?? card).id, of: ledger, at: now, makeID: Self.id)
    }

    @discardableResult
    private func add(_ rows: [Row], into account: Account? = nil) throws -> BankImport {
        let new = try plan(rows, into: account)
        try ledger.add(new, key: key)
        return new
    }

    private func outcomes(_ rows: [Row]) throws -> [BankImport.Outcome] { try plan(rows).entries.map(\.outcome) }

    private let coffee: Row = ("2001-01-05", "Fake Coffee", -500, false)
    private let shop: Row = ("2001-01-06", "Fake Shop", -900, false)
    private let hotel: Row = ("2001-01-07", "Fake Hotel", -7_000, true)

    // MARK: Adding

    func testImportedTransactionsCountAtOnceAsUncategorized() throws {
        try add([coffee, shop])
        XCTAssertEqual(ledger.balance(of: card.id).cents, -1_400)
        let rows = ledger.register(for: card.id)
        XCTAssertEqual(rows.map(\.payee), ["Fake Shop", "Fake Coffee"])
        XCTAssertEqual(rows.map(\.detail), ["Uncategorized", "Uncategorized"])
        XCTAssertEqual(rows.map(\.isImported), [true, true])
        XCTAssertTrue(ledger.transactions.values.allSatisfy { $0.enteredAt == nil })
        XCTAssertEqual(ledger.importKey, key)
    }

    func testTheBanksRowStaysAsItWas() throws {
        try add([coffee])
        var edited = try XCTUnwrap(ledger.transactions.values.first)
        edited.payee = "Fake Nicer Name"
        try ledger.update(edited)
        let row = try XCTUnwrap(ledger.bankRows.values.first)
        XCTAssertEqual(row.cells, ["Posted", "2001-01-05", "Fake Coffee", "-5.00"])
        XCTAssertEqual(row.payee, "Fake Coffee")
        XCTAssertEqual(row.transaction, edited.id)
    }

    func testOverlappingFilesAddNothingTwice() throws {
        try add([coffee, coffee, shop])
        XCTAssertEqual(ledger.transactions.count, 3, "Both coffees are real")
        XCTAssertTrue(try plan([coffee, coffee, shop]).isEmpty)
        XCTAssertEqual(try outcomes([shop, coffee, coffee, coffee]), [.alreadyImported, .alreadyImported, .alreadyImported, .new])
        XCTAssertEqual(try plan([coffee], into: checking).count(.new), 1, "Another account's file is its own")
    }

    func testEveryWayOfCuttingAFileIntoOverlappingPartsGivesTheSameLedger() throws {
        let all: [Row] = [coffee, coffee, shop, ("2001-01-08", "Fake Shop", -900, false), ("2001-01-08", "Fake Coffee", -500, false)]
        try add(all)
        let whole = ledger.transactions
        for cut in 0...all.count {
            for overlap in 0...cut {
                // A bank's file holds whole days, so it never splits the two coffees.
                guard cut != 1, cut - overlap != 1 else { continue }
                try setUpWithError()
                if cut > 0 { try add(Array(all[..<cut])) }
                if cut - overlap < all.count { try add(Array(all[(cut - overlap)...])) }
                XCTAssertEqual(ledger.transactions.count, whole.count)
                XCTAssertEqual(ledger.balance(of: card.id).cents, -3_300)
            }
        }
    }

    func testEditedAndDeletedTransactionsStayThatWay() throws {
        try add([coffee, shop])
        let ids = ledger.activeTransactions().map(\.id)
        var edited = ledger.transactions[ids[0]]!
        edited.date = CalendarDay("2001-02-01")!
        try ledger.update(edited)
        try ledger.setDeleted(true, ids[1])
        XCTAssertTrue(try plan([coffee, shop]).isEmpty)
    }

    func testRowsBeforeTheOpeningBalanceAreCounted() throws {
        try ledger.setOpeningBalance(of: card.id, to: Money(cents: -100), on: CalendarDay("2001-01-06")!)
        XCTAssertEqual(try plan([coffee, coffee, shop]).countBeforeOpening(in: ledger), 2)
        XCTAssertEqual(try plan([coffee], into: checking).countBeforeOpening(in: ledger), 0)
    }

    func testAnArchivedAccountTakesNoImports() throws {
        let new = try plan([coffee])
        try ledger.setArchived(true, card.id)
        let before = ledger
        XCTAssertThrowsError(try ledger.add(new, key: key)) { XCTAssertEqual($0 as? LedgerError, .archivedAccount) }
        XCTAssertTrue(ledger == before)
    }

    func testAnotherKeyIsRefused() throws {
        try add([coffee])
        let new = try plan([shop])
        XCTAssertThrowsError(try ledger.add(new, key: Data(repeating: 8, count: 32)))
    }

    // MARK: Pending

    func testPendingShowsButCountsTowardNothing() throws {
        try add([coffee, hotel])
        XCTAssertEqual(ledger.balance(of: card.id).cents, -500)
        XCTAssertEqual(ledger.netWorth().cents, -500)
        XCTAssertEqual(ledger.activeTransactions().count, 1)
        for rows in [ledger.register(), ledger.register(for: card.id)] {
            XCTAssertEqual(rows.map(\.payee), ["Fake Hotel", "Fake Coffee"])
            XCTAssertEqual(rows.map(\.isPending), [true, false])
        }
        XCTAssertEqual(ledger.register(for: card.id).map { $0.balance?.cents }, [nil, -500])
    }

    func testPendingOnesStayOutOfTheBudget() throws {
        let january = BudgetMonth("2001-01")!
        ledger.resetBudget(from: january)
        let before = ledger.budget(through: january)
        try add([hotel])
        XCTAssertEqual(ledger.budget(through: january), before)
        try add([coffee])
        XCTAssertEqual(ledger.budget(through: january).last?.owed[card.id]?.cents, 500)
    }

    func testTheFinalVersionTakesThePendingOnesPlace() throws {
        try add([hotel])
        var mine = try XCTUnwrap(ledger.transactions.values.first)
        mine = try LedgerTransaction(id: mine.id, date: mine.date, payee: mine.payee, memo: "Fake memo", account: card.id, splits: [Split(food.id, Money(cents: 7_000))])
        try ledger.update(mine)
        let final: Row = ("2001-01-09", "Fake Hotel Springfield", -7_000, false)
        XCTAssertEqual(try outcomes([final]), [.settles])
        try add([final])
        XCTAssertEqual(ledger.transactions.count, 1)
        let after = try XCTUnwrap(ledger.transactions[mine.id])
        XCTAssertEqual(after.lines, mine.lines, "My category stays")
        XCTAssertEqual([after.memo, after.payee, after.date.text], ["Fake memo", "Fake Hotel Springfield", "2001-01-09"])
        XCTAssertEqual(ledger.balance(of: card.id).cents, -7_000)
        XCTAssertTrue(ledger.pendingTransactions.isEmpty)
        XCTAssertTrue(try plan([final]).isEmpty)
        XCTAssertTrue(try plan([hotel]).isEmpty, "An older file again")
    }

    func testMyOwnPayeeDateAndTipAreKept() throws {
        try add([hotel])
        let id = try XCTUnwrap(ledger.transactions.keys.first)
        try ledger.update(LedgerTransaction(id: id, date: CalendarDay("2001-01-06")!, payee: "Fake Holiday", account: card.id, splits: [Split(food.id, Money(cents: 8_000))]))
        try add([("2001-01-08", "Fake Hotel", -8_000, false)])
        XCTAssertEqual(ledger.transactions.count, 1)
        XCTAssertEqual(ledger.transactions[id]?.payee, "Fake Holiday")
        XCTAssertEqual(ledger.transactions[id]?.date.text, "2001-01-06")
    }

    func testOnlyASureMatchSettles() throws {
        try add([hotel])
        let others: [Row] = [("2001-01-08", "Fake Hotel", -7_100, false), ("2001-01-06", "Fake Hotel", -7_000, false), ("2001-01-15", "Fake Hotel", -7_000, false),
                             ("2001-01-08", "Bakery Fake", -7_000, false), ("2001-01-08", "Fake Hotel", 7_000, false)]
        for other in others { XCTAssertEqual(try outcomes([other]), [.new]) }
        let final: Row = ("2001-01-08", "Fake Hotel", -7_000, false)
        XCTAssertEqual(try outcomes([hotel, final]), [.alreadyImported, .new], "The file still has it as pending")
        XCTAssertEqual(Set(try outcomes([final, final])), [.settles, .new], "One settles one")
    }

    func testTwoIdenticalPendingOnesAreSettledSeparately() throws {
        try add([hotel, hotel])
        let final: Row = ("2001-01-07", "Fake Hotel", -7_000, false)
        try add([final, final])
        XCTAssertEqual(ledger.transactions.count, 2)
        XCTAssertEqual(ledger.balance(of: card.id).cents, -14_000)
    }

    func testAPendingOneFromAnOlderFileIsNotAddedAfterItSettled() throws {
        let final: Row = ("2001-01-08", "Fake Hotel", -7_000, false)
        try add([final])
        XCTAssertEqual(try outcomes([hotel]), [.alreadyImported])
        XCTAssertEqual(try outcomes([final, hotel]), [.alreadyImported, .pending], "The same file has both, so they are two purchases")
    }

    func testADeletedPendingOneDoesNotHideTheRealOne() throws {
        try add([hotel])
        try ledger.setDeleted(true, XCTUnwrap(ledger.transactions.keys.first))
        XCTAssertEqual(try outcomes([("2001-01-08", "Fake Hotel", -7_000, false)]), [.new])
    }

    private func transit(_ day: Int, _ isPending: Bool) -> Row { ("2001-01-0\(day)", "Fake Transit", -275, isPending) }

    func testLookAlikesArePairedByDayWhateverTheFilesOrder() throws {
        for days in [[5, 6], [6, 5]] {
            try setUpWithError()
            try add(days.map { transit($0, true) })
            let fifth = try XCTUnwrap(ledger.transactions.values.first { $0.date.text == "2001-01-05" })
            try ledger.update(LedgerTransaction(id: fifth.id, date: fifth.date, payee: fifth.payee, account: card.id, splits: [Split(food.id, Money(cents: 275))]))
            XCTAssertEqual(try outcomes(days.map { transit($0, false) }), [.settles, .settles])
            try add(days.map { transit($0, false) })
            XCTAssertEqual(ledger.register().map(\.detail), ["Uncategorized", "Fake Food"])
            XCTAssertEqual(ledger.register().map(\.date.text), ["2001-01-06", "2001-01-05"])
            XCTAssertTrue(ledger.pendingTransactions.isEmpty)
        }
    }

    func testTheClosestPayeeIsPairedFirst() throws {
        // The IDs differ with each number, so a pairing that only worked by luck would fail.
        for number in 0..<30 {
            for (northDay, southDay) in [(5, 5), (5, 6), (6, 5)] {
                try setUpWithError()
                func row(_ name: String, _ day: Int, _ isPending: Bool) -> Row { ("2001-01-0\(day)", "Fake Pay \(number) \(name)", -700, isPending) }
                try add([row("Fake", northDay, true), row("Fake South", southDay, true)])
                let north = try XCTUnwrap(ledger.transactions.values.first { $0.payee.hasSuffix(" Fake") })
                try ledger.update(LedgerTransaction(id: north.id, date: north.date, payee: north.payee, account: card.id,
                                                    splits: [Split(food.id, Money(cents: 700))]))
                // The first posts on the day the other was bought.
                try add([row("Fake South", 6, false), row("Fake", 6, false)])
                XCTAssertEqual(ledger.transactions.count, 2)
                XCTAssertEqual(ledger.transactions[north.id]?.payee, north.payee)
                XCTAssertTrue(ledger.pendingTransactions.isEmpty)
            }
        }
    }

    func testPayeesThatOnlyStartTheSameWayWaitForReview() throws {
        try add([("2001-01-05", "Fake Pay North", -700, true)])
        XCTAssertEqual(try outcomes([("2001-01-05", "Fake Pay South", -700, false)]), [.new])
        XCTAssertEqual(try outcomes([("2001-01-05", "FAKE PAY NORTH #12 Springfield", -700, false)]), [.settles])
        try setUpWithError()
        try add([("2001-01-05", "", -700, true)])
        XCTAssertEqual(try outcomes([("2001-01-05", "", -700, false)]), [.new], "No fake payee says nothing")
    }

    func testOnlyTheLaterLookAlikeIsPosted() throws {
        try add([transit(6, true), transit(5, true)])
        try add([transit(6, false)])
        XCTAssertEqual(ledger.transactions.count, 2)
        XCTAssertEqual(ledger.pendingTransactions.compactMap { ledger.transactions[$0]?.date.text }, ["2001-01-05"])
    }

    /// Small files full of look-alikes, in any order.
    func testAnyFileTwiceAddsNothingAndItsOrderNeverMatters() throws {
        let payees = ["Fake Transit", "Fake Transit Downtown", "Fake Tram", "Fake"]
        for _ in 0..<400 {
            let files: [[Row]] = (0..<3).map { _ in
                (0..<Int.random(in: 1...6)).map { _ in
                    ("2001-01-\(Int.random(in: 10...20))", payees.randomElement()!, [-275, -300].randomElement()!, Bool.random())
                }
            }
            try setUpWithError()
            for file in files {
                try add(file)
                let again = try plan(file.shuffled())
                XCTAssertTrue(again.isEmpty)
                XCTAssertEqual(again.count(.alreadyImported), file.count)
            }
            let first = ledger
            // The accounts stay, because their IDs are part of each row's.
            ledger = try Ledger(accounts: [card, checking], categories: [food], transactions: [])
            for file in files { try add(file.shuffled()) }
            XCTAssertTrue(ledger == first)
        }
    }

    // MARK: Undo

    func testUndoTakesBackAWholeImportAndNothingElse() throws {
        try add([coffee, hotel])
        let before = ledger
        let second = try add([shop, ("2001-01-09", "Fake Hotel", -7_000, false)]), after = ledger
        try ledger.undo(second)
        XCTAssertEqual(ledger.register(), before.register())
        XCTAssertEqual(ledger.balances(), before.balances())
        XCTAssertEqual(ledger.pendingTransactions.count, 1)
        try ledger.add(second, key: key)
        XCTAssertTrue(ledger == after)
        try ledger.undo(second)
        XCTAssertEqual(try outcomes([shop, ("2001-01-09", "Fake Hotel", -7_000, false)]), [.new, .settles], "It can be imported again")
        try add([shop])
        XCTAssertEqual(ledger.balance(of: card.id).cents, -1_400)
    }

    func testALedgerWithBankRowsIsCheckedWhenLoaded() throws {
        try add([coffee])
        func load(_ accounts: [Account], _ transactions: [LedgerTransaction], files: [ImportedFile]) throws -> Ledger {
            try Ledger(accounts: accounts, categories: [food], transactions: transactions, bankRows: Array(ledger.bankRows.values),
                       importedFiles: files, bankLayouts: ledger.bankLayouts, importKey: key)
        }
        let entries = Array(ledger.transactions.values), files = Array(ledger.importedFiles.values)
        XCTAssertTrue(try load([card, checking], entries, files: files) == ledger)
        XCTAssertThrowsError(try load([card, checking], [], files: files))
        XCTAssertThrowsError(try load([checking], [], files: files))
        XCTAssertThrowsError(try load([card, checking], entries, files: []))
    }
}
