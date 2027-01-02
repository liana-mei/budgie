import BudgieCore
import BudgieStorage
import XCTest

@MainActor
final class LedgerModelTests: XCTestCase {
    private var folder: URL!
    private let keeper = FakeKeyKeeper()
    private var file: URL { folder.appending(path: "ledger.locked") }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: folder) }

    private func open(_ first: (() throws -> Ledger)? = { try FakeDataGenerator(seed: 1).year() }) -> LedgerModel {
        let model = LedgerModel(folder: folder, appID: "fake.app", ledgerName: "Fake Ledger", keeper: keeper, startingWith: first)
        if model.recoveryCode != nil { model.putOffRecoveryCode() }
        return model
    }

    func testOnlyAnEmptyLedgerIsFilled() throws {
        let year = try FakeDataGenerator(seed: 1).year()
        do { XCTAssertEqual(open().ledger, year) }
        XCTAssertEqual(open { XCTFail("It already holds data"); return Ledger() }.ledger, year)
    }

    func testNothingIsMadeUpUnlessAsked() {
        let model = open(nil)
        XCTAssertEqual(model.ledger, Ledger())
        XCTAssertNil(model.openingProblem)
        XCTAssertTrue(model.rows.isEmpty && model.groups.isEmpty)
    }

    func testADeletedTransactionLeavesTheListAndTotals() throws {
        let model = open()
        let row = try XCTUnwrap(model.rows.first { $0.amount != .zero && $0.transfer.isEmpty })
        let before = model.netWorth
        model.editor.delete(row.id)
        XCTAssertFalse(model.rows.contains { $0.id == row.id })
        XCTAssertEqual(model.netWorth, before - row.amount)
        XCTAssertEqual(model.groups.map(\.total).total(), model.netWorth)
    }

    func testResettingTheBudgetCanBeUndone() throws {
        let model = open(), undo = UndoManager()
        undo.groupsByEvent = false
        model.editor.undoManager = undo
        let before = model.ledger
        undo.beginUndoGrouping()
        model.resetBudget()
        undo.endUndoGrouping()
        XCTAssertEqual(model.ledger.budgetStart, BudgetMonth(.today()))
        XCTAssertTrue(model.ledger.assigned.values.allSatisfy { $0 == .zero })
        XCTAssertEqual(model.ledger.transactions, before.transactions)
        undo.undo()
        XCTAssertEqual(model.ledger, before)
        undo.redo()
        XCTAssertEqual(model.ledger.budgetStart, BudgetMonth(.today()))
    }

    /// Both ways in: the button on the Budget screen, and Reset Budget in Settings.
    func testABudgetCanBeStartedWhenThereIsNone() {
        for reset in [false, true] {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do {
                let model = open(nil)
                model.go(to: .budget)
                XCTAssertNil(model.budgetEditor.sheet)
                if reset { model.resetBudget() } else { model.budgetEditor.start() }
                XCTAssertNotNil(model.budgetEditor.sheet)
                XCTAssertNil(model.notice)
            }
            XCTAssertEqual(open(nil).ledger.budgetStart, BudgetMonth(.today()))
        }
    }

    func testClickingAChartListsItsTransactions() throws {
        let model = open(), all = model.rows.count
        model.go(to: .charts)
        XCTAssertTrue(model.rows.isEmpty)
        model.chartViewer.span = .all
        let series = try XCTUnwrap(model.chartViewer.sheet.series.first { !$0.canOpen })
        model.chartViewer.list(series.id)
        XCTAssertEqual(model.screen, .allTransactions)
        XCTAssertNotNil(model.chartPart)
        XCTAssertTrue(!model.rows.isEmpty && model.rows.count < all)
        XCTAssertTrue(model.rows.allSatisfy { $0.categories.contains { series.categories.contains($0.id) } })
        // A new row would be hidden otherwise.
        model.newTransaction()
        XCTAssertNil(model.chartPart)
        XCTAssertEqual(model.rows.count, all)
    }

    func testStartingOverKeepsABackup() throws {
        let model = open(), year = model.ledger
        let row = try XCTUnwrap(model.rows.first)
        model.editor.delete(row.id)
        let changed = model.ledger
        XCTAssertNotEqual(changed, year)
        model.startOver()
        XCTAssertEqual(model.ledger, year)
        XCTAssertTrue(LedgerStore.backups(in: folder).contains { $0.reason == "Before a restore" })
    }

    func testTheBudgetFollowsTheLedgerAndKeepsAnUnfinishedAmount() throws {
        let model = open()
        model.resetBudget()
        model.go(to: .budget)
        XCTAssertTrue(model.rows.isEmpty)
        let slot = try XCTUnwrap(model.budgetEditor.sheet?.slots(in: BudgetMonth(.today())).first)
        model.budgetEditor.edit(slot)
        model.budgetEditor.type("ten")
        model.go(to: .allTransactions)
        XCTAssertEqual(model.screen, .budget)
        model.budgetEditor.type("10")
        model.go(to: .allTransactions)
        XCTAssertEqual(model.screen, .allTransactions)
        XCTAssertEqual(model.ledger.assigned[slot], Money(cents: 1_000))
        model.go(to: .budget)
        model.find()
        XCTAssertEqual(model.screen, .allTransactions)
        XCTAssertTrue(model.wantsSearch)
    }

    func testAChangedCategoryReachesTheScreens() throws {
        let model = open()
        let category = try XCTUnwrap(model.ledger.categories.values.first { $0.name == "Fake Groceries" })
        model.go(to: .settings(.categories))
        model.categoryEditor.select(category.id)
        model.categoryEditor.type("Fake New Name")
        XCTAssertTrue(model.categoryEditor.saveName())
        XCTAssertEqual(model.ledger.categories[category.id]?.name, "Fake New Name")
        model.go(to: .allTransactions)
        XCTAssertTrue(model.rows.contains { $0.categories.contains { $0.name == "Fake New Name" } })
    }

    func testARenamedAccountReachesTheSidebar() throws {
        let model = open()
        let account = try XCTUnwrap(model.groups.first?.rows.first)
        model.editAccount(account.id)
        model.accountForm?.name = "Fake New Name"
        model.saveAccount()
        XCTAssertTrue(model.groups.flatMap(\.rows).contains { $0.id == account.id && $0.name == "Fake New Name" })
    }

    func testBackupsAreListedWhenTheirTabOpens() {
        let model = open()
        XCTAssertTrue(model.backups.isEmpty)
        model.go(to: .settings(.saves))
        XCTAssertEqual(model.backups.count, 1)
    }

    func testRestoringABackupUpdatesEverything() throws {
        let model = open(), year = model.ledger, rows = model.rows, worth = model.netWorth
        model.go(to: .settings(.saves))
        let backup = try XCTUnwrap(model.backups.first)
        model.go(to: .allTransactions)
        model.editor.delete(try XCTUnwrap(rows.first { $0.amount != .zero && $0.transfer.isEmpty }).id)
        XCTAssertNotEqual(model.netWorth, worth)
        model.go(to: .settings(.saves))
        model.restore(.backup(backup.backup))
        XCTAssertEqual(model.backups.count, 2)
        model.go(to: .allTransactions)
        XCTAssertEqual(model.ledger, year)
        XCTAssertEqual(model.rows, rows)
        XCTAssertEqual(model.netWorth, worth)
    }

    func testSearchingWaitsForAPauseAndClearingDoesNot() async throws {
        let model = open()
        let all = model.rows, payee = try XCTUnwrap(all.first { !$0.payee.isEmpty }?.payee)
        model.search = "nothing has this"
        model.search = payee
        XCTAssertEqual(model.rows, all)
        for _ in 0..<100 where model.rows == all { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.rows, RegisterSearch(all).rows(matching: payee))
        let transfers = RegisterSearch(all).rows(matching: "transfer: fake")
        XCTAssertFalse(transfers.isEmpty)
        XCTAssertTrue(transfers.allSatisfy { !$0.transfer.isEmpty }, "Found by the word, though a symbol is shown")
        XCTAssertEqual(RegisterSearch(all).rows(matching: "⇄ fake"), transfers)
        XCTAssertLessThan(model.rows.count, all.count)
        XCTAssertEqual(model.longestAmounts, LongestAmounts(all), "The columns stay put")
        model.search = ""
        XCTAssertEqual(model.rows, all)
    }

    func testADamagedLedgerCanBeRestoredFromABackup() throws {
        let year = try FakeDataGenerator(seed: 1).year()
        do { _ = open() }
        try Data("not a database".utf8).write(to: file)
        let model = open()
        XCTAssertEqual(model.openingProblem, .damaged)
        let backup = try XCTUnwrap(model.backups.first)
        model.restore(.backup(backup.backup))
        XCTAssertNil(model.openingProblem)
        XCTAssertEqual(model.ledger, year)
        XCTAssertEqual(model.rows.count, year.register().count)
    }

    private func openOn(_ keeper: FakeKeyKeeper) -> LedgerModel {
        LedgerModel(folder: folder, appID: "fake.app", ledgerName: "Fake Ledger", keeper: keeper)
    }

    func testTheCodeIsShownUntilItIsKept() throws {
        do {
            let model = openOn(keeper)
            XCTAssertNotNil(model.recoveryCode)
            XCTAssertTrue(model.isAsking)
            model.putOffRecoveryCode()
            XCTAssertNil(model.recoveryCode)
            XCTAssertFalse(model.hasRecoveryCode)
        }
        do {
            let model = openOn(keeper)
            XCTAssertNotNil(model.recoveryCode, "Shown again the next time")
            model.keepRecoveryCode()
            XCTAssertTrue(model.hasRecoveryCode)
            XCTAssertNil(model.notice)
        }
        XCTAssertNil(openOn(keeper).recoveryCode)
    }

    func testTheCodeUnlocksTheLedgerOnAnotherMac() throws {
        let year = try FakeDataGenerator(seed: 1).year(), other = FakeKeyKeeper()
        var code = ""
        do {
            let model = open()
            model.newRecoveryCode()
            code = try XCTUnwrap(model.recoveryCode).text
            model.keepRecoveryCode()
        }
        let model = openOn(other)
        XCTAssertEqual(model.openingProblem, .needsRecoveryCode)
        XCTAssertNil(model.recoveryCode)
        for (typed, problem) in [(RecoveryCode().text, StorageError.needsRecoveryCode), (code, nil)] {
            model.ask(.unlock)
            model.passphrase = typed
            model.passphraseEntered()
            XCTAssertEqual(model.openingProblem, problem)
            XCTAssertEqual(model.notice, problem == nil ? nil : StorageError.wrongRecoveryCode.message)
            model.notice = nil
        }
        XCTAssertEqual(model.ledger, year)
        XCTAssertTrue(model.hasRecoveryCode)
    }
}
