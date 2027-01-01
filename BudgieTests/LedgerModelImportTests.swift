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
        for (index, account, summary) in [(0, checking, "6 new"), (1, checking, "2 new, 4 already imported"), (2, card, "4 new, 2 pending"),
                                          (3, card, "1 new, 1 no longer pending, 5 already imported")] {
            model.go(to: .account(account))
            try choose(index, model)
            XCTAssertEqual(model.importForm?.summary, summary)
            XCTAssertEqual(model.importForm?.warnings, [])
            save(model)
        }
        XCTAssertEqual((model.ledger.balance(of: checking) - start[checking]!).cents, 212_372)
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
        XCTAssertEqual(model.importForm?.summary, "6 new")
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
}
