import BudgieCore
import BudgieStorage
import XCTest

@MainActor
final class LedgerModelImportTests: XCTestCase {
    private var folder: URL!
    private let keeper = FakeKeyKeeper(), undo = UndoManager()

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: folder) }

    private func open() -> LedgerModel {
        let model = LedgerModel(folder: folder, appID: "fake.app", ledgerName: "Fake Ledger", keeper: keeper) { try FakeDataGenerator(seed: 1).year() }
        if model.recoveryCode != nil { model.putOffRecoveryCode() }
        undo.groupsByEvent = false
        model.editor.undoManager = undo
        return model
    }

    private func account(_ name: String, _ model: LedgerModel) throws -> RecordID<Account> {
        try XCTUnwrap(model.ledger.accounts.values.first { $0.name == name }?.id)
    }

    private func choose(_ index: Int, _ model: LedgerModel) throws {
        model.openBankFile(Data(FakeBankFiles.all()[index].text.utf8), named: FakeBankFiles.all()[index].name)
        XCTAssertNotNil(model.importForm)
    }

    private func save(_ model: LedgerModel) {
        undo.beginUndoGrouping()
        model.saveImport()
        undo.endUndoGrouping()
        XCTAssertNil(model.importForm)
    }

    func testTheFakeFilesImportWithoutCorrections() throws {
        let model = open(), checking = try account("Fake Checking", model), card = try account("Fake Card", model)
        let start = model.ledger.balances()
        for (index, account, summary) in [(0, checking, "5 new, 1 already entered"), (1, checking, "2 new, 4 already imported"), (2, card, "4 new, 2 pending"),
                                          (3, card, "1 new, 1 no longer pending, 5 already imported")] {
            model.go(to: .account(account))
            try choose(index, model)
            XCTAssertEqual(model.importForm?.summary, summary)
            XCTAssertEqual(model.importForm?.warnings, [])
            save(model)
        }
        XCTAssertEqual((model.ledger.balance(of: checking) - start[checking]!).cents, -27_628, "The pay was already there")
        XCTAssertEqual((model.ledger.balance(of: card) - start[card]!).cents, -14_575)
        XCTAssertEqual(model.ledger.pendingTransactions.count, 1)
        XCTAssertEqual(model.rows.first?.payee, "Fake Noodle Bar")
        XCTAssertEqual(model.netWorth, model.ledger.netWorth())
        XCTAssertEqual(open().openingProblem, .inUse)
    }

    func testEverythingAboutAnImportIsSaved() throws {
        let saved: Ledger
        do {
            let model = open()
            model.go(to: .account(try account("Fake Card", model)))
            try choose(2, model)
            save(model)
            saved = model.ledger
            XCTAssertEqual(saved.bankRows.count, 6)
        }
        let model = open()
        XCTAssertTrue(model.ledger == saved)
        // The account is recognised from its last file, and so is every row.
        try choose(2, model)
        XCTAssertEqual(model.importForm?.account, try account("Fake Card", model))
        XCTAssertEqual(model.importForm?.summary, "6 already imported")
        XCTAssertEqual(model.importForm?.warnings, ["No new transactions to import!"])
        model.saveImport()
        XCTAssertNotNil(model.importForm, "There is nothing to import")
    }

    func testNewRowsSlideInAndAreMarkedForAMoment() async throws {
        let model = open(), card = try account("Fake Card", model)
        model.go(to: .account(card))
        try choose(2, model)
        save(model)
        XCTAssertEqual(model.arrival?.added.count, 6)
        for _ in 0..<100 where model.arrival?.isWaiting == true { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.arrival?.isWaiting, false)

        model.search = "Fake Hotel"
        try choose(3, model)
        save(model)
        XCTAssertEqual(model.search, "", "A search could hide what is new")
        let arrival = try XCTUnwrap(model.arrival)
        XCTAssertEqual(Set(model.rows.filter(arrival.marks).map(\.payee)), ["Fake Transit", "Fake Hotel Springfield"])
        XCTAssertFalse(model.rows.contains { $0.payee == "Fake Hotel Springfield" && arrival.hides($0) }, "It was already in the list")
        model.go(to: .allTransactions)
        XCTAssertNil(model.arrival)
    }

    func testUndoAndRedo() throws {
        let model = open()
        model.go(to: .account(try account("Fake Card", model)))
        let rows = model.rows, worth = model.netWorth
        try choose(2, model)
        save(model)
        let after = model.ledger
        XCTAssertEqual(model.rows.count, rows.count + 6)
        undo.undo()
        XCTAssertEqual(model.rows, rows)
        XCTAssertEqual(model.netWorth, worth)
        undo.redo()
        XCTAssertTrue(model.ledger == after)
    }

    func testAnAccountMustBeChosen() throws {
        let model = open()
        try choose(0, model)
        XCTAssertNil(model.importForm?.account)
        XCTAssertNil(model.importForm?.plan)
        model.saveImport()
        XCTAssertNotNil(model.importForm)
        model.importForm?.account = try account("Fake Checking", model)
        XCTAssertEqual(model.importForm?.summary, "5 new, 1 already entered")
        XCTAssertTrue(model.isAsking)
    }

    func testCorrectingTheLayoutIsRemembered() throws {
        let model = open(), checking = try account("Fake Checking", model), before = model.ledger.balance(of: checking)
        model.go(to: .account(checking))
        try choose(0, model)
        model.importForm?.layout.isFlipped = true
        model.importForm?.layout.payee = nil
        save(model)
        XCTAssertEqual((model.ledger.balance(of: checking) - before).cents, -224_775)
        try choose(1, model)
        XCTAssertEqual(model.importForm?.layout.isFlipped, true)
        XCTAssertNil(model.importForm?.layout.payee)
    }

    func testAFileThatCannotBeReadSaysWhy() {
        let model = open()
        model.openBankFile(Data("Fake words".utf8), named: "Fake.csv")
        XCTAssertNil(model.importForm)
        XCTAssertEqual(model.notice, BankFile.Problem.noTransactions.message)
    }

    func testPendingCanBeSearchedFor() throws {
        let model = open()
        model.go(to: .account(try account("Fake Card", model)))
        try choose(2, model)
        save(model)
        XCTAssertEqual(RegisterSearch(model.rows).rows(matching: "pending").map(\.payee), ["Fake Noodle Bar", "Fake Hotel"])
    }

    func testIDsNeedTheKey() {
        let ids = BankRowID(nil)
        XCTAssertEqual(ids.key.count, 32)
        XCTAssertEqual("\(ids)", "BankRowID(hidden)")
        XCTAssertEqual(ids.make("Fake Shop"), BankRowID(ids.key).make("Fake Shop"))
        XCTAssertNotEqual(ids.make("Fake Shop"), ids.make("Fake Shop 2"))
        XCTAssertNotEqual(ids.make("Fake Shop"), BankRowID(nil).make("Fake Shop"))
    }

    func testTheFileNameAndHeadingsAreSaved() throws {
        do {
            let model = open()
            model.go(to: .account(try account("Fake Card", model)))
            try choose(2, model)
            save(model)
        }
        let model = open()
        model.go(to: .account(try account("Fake Card", model)))
        let row = try XCTUnwrap(model.rows.first { $0.payee == "Fake Cup" }, "Cleaned")
        let record = try XCTUnwrap(model.ledger.source(of: row.id.transaction)?.records.first)
        XCTAssertEqual(record.file?.name, "Fake Card 1.csv")
        XCTAssertEqual(record.cells.map(\.title), ["Status", "Transaction Date", "Description", "Debit", "Credit"])
        XCTAssertEqual(record.row.payee, "SQ *Fake Cup 0423")
        XCTAssertEqual(record.row.name, "Fake Cup")

        model.editor.showSource(of: row.id)
        XCTAssertEqual(model.editor.shownSource, row.id.transaction)
        let other = try XCTUnwrap(model.rows.first { $0.payee == "Fake Hotel" })
        model.editor.select(other.id)
        XCTAssertEqual(model.editor.shownSource, other.id.transaction, "It follows the selection")
        model.editor.closeSource()
        model.editor.select(row.id)
        XCTAssertNil(model.editor.shownSource, "Selecting alone doesn't open it")
        model.editor.showSource(of: row.id)
        model.go(to: .allTransactions)
        XCTAssertNil(model.editor.shownSource)
    }

    func testCleaningUpWithNothingToClean() throws {
        let model = open(), before = model.ledger
        model.cleanUpPayees()
        XCTAssertEqual(model.notice, "There are no imported payees to clean up.")
        XCTAssertTrue(model.ledger == before)
        XCTAssertFalse(undo.canUndo)
    }

    // MARK: Reviewing

    private func step(_ work: () -> Void) {
        undo.beginUndoGrouping()
        work()
        undo.endUndoGrouping()
    }

    private func importing(_ files: [Int], _ model: LedgerModel) throws {
        for index in files {
            model.go(to: .account(try account(FakeBankFiles.all()[index].name.contains("Card") ? "Fake Card" : "Fake Checking", model)))
            try choose(index, model)
            save(model)
        }
        model.go(to: .allTransactions)
    }

    private func sections(_ model: LedgerModel) -> [RegisterSection] { RegisterSection.all(model.rows).map(\.section) }
    private func waiting(_ model: LedgerModel) -> [RegisterRow] { model.rows.filter(\.isToReview) }

    func testAllTransactionsListsPendingThenWhatToReview() throws {
        let model = open()
        XCTAssertEqual(sections(model), [.ledger])
        XCTAssertEqual(model.reviewCount, 0)
        try importing([0, 2], model)
        XCTAssertEqual(sections(model), [.pending, .review, .ledger])
        XCTAssertEqual(model.reviewCount, 10)
        XCTAssertEqual(waiting(model).count, 10)
        XCTAssertEqual(model.rows.filter(\.isPending).count, 2, "Never up for review")
        XCTAssertEqual(waiting(model).filter(\.isMatched).map(\.payee), ["Fake Employer"], "The name already there stays")
        model.search = "matched"
        XCTAssertEqual(RegisterSearch(model.rows).rows(matching: "matched").count, 1)
    }

    func testApprovingOneSeveralOrAll() throws {
        let model = open()
        try importing([0, 2], model)
        let editor = model.editor, before = model.ledger, balances = model.ledger.balances(), first = waiting(model)
        editor.select(first[0].id)
        step { editor.approve([first[0].id], in: model.rows) }
        XCTAssertEqual(model.reviewCount, 9)
        XCTAssertEqual(editor.selected, first[1].id, "On to the next one")
        XCTAssertEqual(model.ledger.balances(), balances, "It already counted")

        editor.pick(first[3].id, in: model.rows, isRange: true)
        XCTAssertEqual(editor.picked, Set(first[1...3].map(\.id)))
        editor.pick(first[2].id, in: model.rows, isRange: false)
        editor.pick(model.rows.last!.id, in: model.rows, isRange: false)
        XCTAssertEqual(editor.picked, [], "One outside the section is only selected")
        editor.select(first[1].id)
        editor.pick(first[3].id, in: model.rows, isRange: false)
        step { editor.approve(editor.picked, in: model.rows) }
        XCTAssertEqual(waiting(model).count, 7)
        XCTAssertEqual(editor.selected, first[2].id)
        step { editor.approve(Set(waiting(model).map(\.id)), in: model.rows) }
        XCTAssertEqual(sections(model), [.pending, .ledger])
        XCTAssertNil(editor.selected)
        for _ in 1...3 { undo.undo() }
        XCTAssertTrue(model.ledger == before)
        for _ in 1...3 { undo.redo() }
        XCTAssertEqual(model.reviewCount, 0)
    }

    func testChoosingACategoryApproves() throws {
        let model = open(), editor = model.editor
        try importing([0], model)
        let row = try XCTUnwrap(waiting(model).first { $0.payee == "Fake Water Company" }), before = model.ledger
        editor.beginEditing(row.id)
        editor.type("Fake Water", at: .payee)
        step { editor.commit() }
        XCTAssertEqual(waiting(model).filter { $0.payee == "Fake Water" }.count, 1, "A name alone doesn't")
        editor.beginEditing(row.id, at: .category)
        editor.type("Fake Household", at: .category)
        step { _ = editor.command(.submit, at: .category); editor.commit() }
        XCTAssertEqual(model.reviewCount, 5)
        let after = model.ledger
        undo.undo()
        XCTAssertEqual(model.reviewCount, 6)
        undo.undo()
        XCTAssertTrue(model.ledger == before)
        undo.redo()
        undo.redo()
        XCTAssertTrue(model.ledger == after)
    }

    func testEditingShowsWhatWasImportedWhereItDiffers() throws {
        let model = open(), editor = model.editor
        try importing([0, 2], model)
        func shown(_ payee: String) throws -> [EntryPlace: String] {
            let row = try XCTUnwrap(waiting(model).first { $0.payee == payee })
            editor.beginEditing(row.id)
            defer { editor.cancel() }
            let places: [EntryPlace] = [.date, .account, .payee, .category, .memo, .outflow, .inflow]
            return Dictionary(uniqueKeysWithValues: places.compactMap { place in editor.importedText(at: place).map { (place, $0) } })
        }
        XCTAssertEqual(try shown("Fake Cup"), [.payee: "SQ *Fake Cup 0423"])
        XCTAssertEqual(try shown("Fake Cinema"), [:], "Nothing was changed")
        let pay = try shown("Fake Employer")
        XCTAssertEqual(pay, [.date: DateStyle().text(CalendarDay("2001-12-14")!), .payee: "FAKE EMPLOYER PAYROLL"], "One already entered keeps its own date")

        let row = try XCTUnwrap(waiting(model).first { $0.payee == "Fake Cinema" })
        editor.beginEditing(row.id)
        editor.type("20.00", at: .outflow)
        XCTAssertNil(editor.importedText(at: .outflow), "Compared with what is saved")
        step { editor.commit() }
        XCTAssertEqual(try shown("Fake Cinema"), [.outflow: "$18.50"])
        editor.beginNew()
        XCTAssertNil(editor.importedText(at: .payee))
    }

    func testAPaymentAndATipFromTheFakeFiles() throws {
        let saved: Ledger
        do {
            let model = open(), editor = model.editor
            try importing([2, 3, 4], model)
            let card = try account("Fake Card", model)
            model.go(to: .account(card))
            try choose(5, model)
            XCTAssertEqual(model.importForm?.summary, "1 new, 1 matched as transfers")
            save(model)
            XCTAssertEqual(model.rows.filter { model.arrival?.marks($0) == true }.count, 2, "Both sides are pointed out")
            model.go(to: .allTransactions)
            let payment = waiting(model).filter { !$0.transfer.isEmpty }
            XCTAssertEqual(payment.map(\.transfer), ["⇄ Fake Card"], "One row, from the side the money left")

            let bar = try XCTUnwrap(waiting(model).first { $0.payee == "Fake Noodle Bar" }), before = model.ledger
            let choices = try XCTUnwrap(model.matches[bar.id.transaction])
            XCTAssertEqual(choices.map(\.isLikely), [true])
            step { editor.join(choices[0].match) }
            XCTAssertEqual(model.ledger.pendingTransactions, [])
            XCTAssertEqual(editor.selected, bar.id)
            saved = model.ledger
            step { editor.separate(bar.id.transaction) }
            XCTAssertTrue(model.ledger == before)
            undo.undo()
            XCTAssertTrue(model.ledger == saved)
            XCTAssertNil(model.notice)
        }
        XCTAssertTrue(open().ledger == saved, "Every match and mark is saved")
    }
}
