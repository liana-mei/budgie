import AppKit
import BudgieCore
import SwiftUI
import XCTest

@MainActor
final class RegisterEditorTests: XCTestCase {
    /// A ledger in memory, with the editor on top of it.
    @MainActor private final class Desk {
        var ledger = Ledger()
        var columns = AmountColumns.outAndIn
        var hidden: Set<RegisterColumn> = []
        var dates = DateStyle()
        var failSaving = false
        var reported: [String] = []
        let undo = UndoManager()
        let checking = Account(name: "Fake Checking", kind: .checking)
        let savings = Account(name: "Fake Savings", kind: .savings)
        let brokerage = Account(name: "Fake Brokerage", kind: .brokerage)
        let food = BudgetCategory(name: "Fake Food"), home = BudgetCategory(name: "Fake Home Goods")
        let investing = BudgetCategory(name: "Fake Investing")

        struct Broken: Error {}

        lazy var editor = RegisterEditor(
            ledger: { self.ledger },
            save: { change in
                if self.failSaving { throw Broken() }
                var new = self.ledger
                try change(&new)
                self.ledger = new
            },
            columns: { self.columns }, hidden: { _ in self.hidden }, dates: { self.dates }, today: { CalendarDay("2001-03-15")! }, report: { self.reported.append($0) })

        init() throws {
            for account in [checking, savings, brokerage] { try ledger.add(account) }
            for category in [food, home, investing] { try ledger.add(category) }
            undo.groupsByEvent = false
            editor.undoManager = undo
            editor.account = checking.id
        }

        /// Types into the box with the cursor, then presses Tab.
        func tab(_ text: String? = nil) {
            guard let place = editor.focus.place else { return XCTFail("No box has the cursor") }
            if let text { editor.type(text, at: place) }
            step { _ = editor.command(.next, at: place) }
        }
        func step(_ work: () -> Void) {
            undo.beginUndoGrouping()
            work()
            undo.endUndoGrouping()
        }
        var entries: [LedgerTransaction] { ledger.activeTransactions() }
    }

    func testANewRowStartsTodayUnlessItFollowsASavedOne() throws {
        let desk = try Desk()
        func fill(_ date: String) {
            for text in [date, "Fake Grocer", "foo", "", "12.5"] { desk.tab(text) }
        }
        desk.editor.beginNew()
        fill("2001-02-02")
        desk.tab()
        XCTAssertEqual(desk.editor.text(at: .date), "2001-02-02", "Follows the one just saved")
        desk.editor.cancel()
        desk.editor.beginNew()
        XCTAssertEqual(desk.editor.text(at: .date), "2001-03-15", "Started fresh")

        // Asking for a new row while one is typed saves it, so the next one follows it.
        fill("2001-02-03")
        desk.step { desk.editor.beginNew() }
        XCTAssertEqual(desk.entries.count, 2)
        XCTAssertEqual(desk.editor.text(at: .date), "2001-02-03")
        // An untouched row has nothing to save, so this starts fresh.
        desk.editor.beginNew()
        XCTAssertEqual(desk.editor.text(at: .date), "2001-03-15")

        // A date with only a day typed also counts from today.
        fill("4")
        desk.tab()
        XCTAssertEqual(desk.entries.last?.date.text, "2001-03-04")
    }

    func testTabbingThroughARowSavesItAndOpensTheNext() throws {
        let desk = try Desk()
        desk.editor.beginNew()
        XCTAssertEqual(desk.editor.text(at: .date), "2001-03-15")
        desk.tab("2001-03-02")
        desk.tab("Fake Grocer")
        desk.tab("foo")
        desk.tab("Fake memo")
        desk.tab("12.5")
        desk.tab()
        let entry = try XCTUnwrap(desk.entries.first)
        XCTAssertEqual(entry.date.text, "2001-03-02")
        XCTAssertEqual([entry.payee, entry.memo], ["Fake Grocer", "Fake memo"])
        XCTAssertEqual(entry.lines, [.account(desk.checking.id, Money(cents: -1_250)), .category(desk.food.id, Money(cents: 1_250))])
        XCTAssertNotNil(entry.enteredAt)
        XCTAssertEqual(desk.editor.target, .new)
        XCTAssertEqual(desk.editor.focus.place, .date)
        XCTAssertEqual(desk.editor.text(at: .date), "2001-03-02", "The next row starts with the last date used")
        XCTAssertEqual(desk.editor.text(at: .payee), "")
    }

    func testUndoAndRedo() throws {
        let desk = try Desk()
        desk.editor.beginNew()
        for text in ["", "Fake Shop", "food", "", "", "20"] { desk.tab(text.isEmpty ? nil : text) }
        let id = try XCTUnwrap(desk.entries.first).id
        let row = RegisterRow.ID(transaction: id, account: desk.checking.id)
        desk.editor.cancel()

        desk.editor.beginEditing(row)
        desk.editor.type("Fake Store", at: .payee)
        desk.step { XCTAssertTrue(desk.editor.commit()) }
        desk.step { desk.editor.delete(row) }
        XCTAssertEqual(desk.entries.count, 0)

        desk.undo.undo()
        XCTAssertEqual(desk.entries.map(\.payee), ["Fake Store"])
        desk.undo.undo()
        XCTAssertEqual(desk.entries.map(\.payee), ["Fake Shop"])
        desk.undo.undo()
        XCTAssertEqual(desk.entries.count, 0)
        desk.undo.redo()
        desk.undo.redo()
        XCTAssertEqual(desk.entries.map(\.payee), ["Fake Store"])
        desk.undo.redo()
        XCTAssertEqual(desk.entries.count, 0)
        desk.editor.reset()
        let after = desk.ledger
        while desk.undo.canUndo { desk.undo.undo() }
        XCTAssertTrue(desk.ledger == after, "Nothing left to undo once the ledger is replaced")
        XCTAssertEqual(desk.reported, [])
    }

    func testAnUndoThatFailsCanBeTriedAgain() throws {
        let desk = try Desk()
        desk.editor.beginNew()
        for text in ["", "Fake Shop", "food", "", "", "20"] { desk.tab(text.isEmpty ? nil : text) }
        let row = RegisterRow.ID(transaction: try XCTUnwrap(desk.entries.first).id, account: desk.checking.id)
        desk.step { desk.editor.delete(row) }
        func failOnce(_ work: () -> Void) {
            let before = desk.ledger
            desk.failSaving = true
            work()
            RunLoop.main.run(until: .now + 0.05)
            desk.failSaving = false
            XCTAssertTrue(desk.ledger == before)
        }
        failOnce { desk.undo.undo() }
        XCTAssertFalse(desk.undo.canRedo)
        desk.undo.undo()
        XCTAssertEqual(desk.entries.count, 1, "The delete is taken back on the second try")
        failOnce { desk.undo.redo() }
        desk.undo.redo()
        XCTAssertEqual(desk.entries.count, 0)
        desk.undo.undo()
        desk.undo.undo()
        XCTAssertEqual(desk.entries.count, 0, "Back to before it was added")
        XCTAssertEqual(desk.reported.count, 2)
    }

    /// A failed step must never make the retry touch a different transaction.
    func testAFailedStepLeavesItsNeighborsAlone() throws {
        func desk() throws -> (Desk, [RegisterRow.ID]) {
            let desk = try Desk()
            for n in 1...4 {
                try desk.ledger.add(LedgerTransaction(date: CalendarDay(year: 2001, month: 1, day: n)!, payee: "Fake \(n)", account: desk.checking.id,
                                                      splits: [Split(desk.food.id, Money(cents: n))]))
            }
            let rows = desk.entries.map { RegisterRow.ID(transaction: $0.id, account: desk.checking.id) }
            // One step alone, then two changes in a single step.
            desk.step { desk.editor.delete(rows[0]) }
            desk.step { rows[1...2].forEach { desk.editor.delete($0) } }
            return (desk, rows)
        }
        func settle() { RunLoop.main.run(until: .now + 0.05) }
        func fail(_ desk: Desk, _ work: () -> Void) {
            desk.failSaving = true
            work()
            desk.failSaving = false
        }

        // A failed undo of two changes, with an older step below it.
        var (it, rows) = try desk()
        fail(it) { it.undo.undo() }
        settle()
        XCTAssertEqual(it.entries.map(\.payee), ["Fake 4"])
        it.undo.undo()
        XCTAssertEqual(it.entries.map(\.payee), ["Fake 2", "Fake 3", "Fake 4"])
        // A failed undo with an undone step above it, then a failed redo with an older step below it.
        fail(it) { it.undo.undo() }
        settle()
        XCTAssertEqual(it.entries.map(\.payee), ["Fake 2", "Fake 3", "Fake 4"])
        fail(it) { it.undo.redo() }
        settle()
        XCTAssertEqual(it.entries.map(\.payee), ["Fake 2", "Fake 3", "Fake 4"])
        it.undo.redo()
        XCTAssertEqual(it.entries.map(\.payee), ["Fake 4"])

        // A new change arrives before the step back does.
        (it, rows) = try desk()
        it.undo.undo()
        fail(it) { it.undo.redo() }
        it.step { it.editor.delete(rows[3]) }
        settle()
        XCTAssertEqual(it.entries.map(\.payee), ["Fake 2", "Fake 3"])

        // So does a second undo.
        (it, rows) = try desk()
        fail(it) { it.undo.undo() }
        it.undo.undo()
        settle()
        XCTAssertEqual(it.entries.map(\.payee), ["Fake 1", "Fake 4"])
    }

    func testUndoLeavesAnUnsavedEditAlone() throws {
        let desk = try Desk()
        desk.editor.beginNew()
        for text in ["", "Fake Shop", "food", "", "", "20"] { desk.tab(text.isEmpty ? nil : text) }
        XCTAssertNotNil(desk.editor.undoFromBoxes)
        desk.editor.cancel()
        desk.editor.beginEditing(.init(transaction: try XCTUnwrap(desk.entries.first).id, account: desk.checking.id))
        XCTAssertNotNil(desk.editor.undoFromBoxes)
        desk.editor.type("Fake Store", at: .payee)
        XCTAssertNil(desk.editor.undoFromBoxes)
    }

    func testAShortDateStaysNearTheRowBeingEdited() throws {
        let desk = try Desk()
        let old = try LedgerTransaction(date: CalendarDay("2001-01-20")!, payee: "Fake Old", account: desk.checking.id, splits: [Split(desk.food.id, Money(cents: 5))])
        try desk.ledger.add(old)
        desk.editor.beginNew()
        for text in ["2002-11-05", "Fake New", "food", "", "", "20"] { desk.tab(text.isEmpty ? nil : text) }
        for (typed, saved) in [("7", "2001-01-07"), ("3-6", "2001-03-06")] {
            desk.editor.cancel()
            desk.editor.beginEditing(.init(transaction: old.id, account: desk.checking.id))
            desk.editor.type(typed, at: .date)
            desk.step { XCTAssertTrue(desk.editor.commit()) }
            XCTAssertEqual(desk.ledger.transactions[old.id]?.date.text, saved)
        }
    }

    func testTypingInAnotherDateStyle() throws {
        let desk = try Desk()
        desk.dates = try XCTUnwrap(DateStyle(rawValue: "dd/mm/yy"))
        desk.editor.beginNew()
        XCTAssertEqual(desk.editor.text(at: .date), "15/03/01")
        for text in ["3/6", "Fake Shop", "food", "", "", "20"] { desk.tab(text.isEmpty ? nil : text) }
        let entry = try XCTUnwrap(desk.entries.first)
        XCTAssertEqual(entry.date.text, "2001-06-03", "The day comes first")
        desk.editor.cancel()
        desk.editor.beginEditing(.init(transaction: entry.id, account: desk.checking.id))
        desk.editor.type("Fake Store", at: .payee)
        desk.step { XCTAssertTrue(desk.editor.commit()) }
        XCTAssertEqual(desk.entries.first?.date, entry.date, "Editing something else leaves the date alone")
    }

    func testTwoDigitYearsAfterAVeryOldRow() throws {
        let desk = try Desk()
        desk.dates = try XCTUnwrap(DateStyle(rawValue: "mm/dd/yy"))
        func add(_ date: String?) { for text in [date, "Fake Shop", "food", nil, nil, "20"] { desk.tab(text) } }
        desk.editor.beginNew()
        add("1950-03-05")
        add(nil)
        XCTAssertEqual(desk.entries.map(\.date.year), [1950, 1950], "Left as it was, the date keeps its century")
        add("1/2/01")
        XCTAssertEqual(desk.entries.last?.date.text, "2001-01-02", "Typed, it is near today")
    }

    func testAnArchivedAccountTakesNoNewRows() throws {
        let desk = try Desk()
        try desk.ledger.setArchived(true, desk.checking.id)
        desk.editor.beginNew()
        XCTAssertNil(desk.editor.target)
        XCTAssertEqual(desk.reported.count, 1)
    }

    func testTransfers() throws {
        let desk = try Desk()
        desk.editor.beginNew()
        desk.tab()
        desk.tab()
        desk.tab("savings")
        XCTAssertEqual(desk.editor.focus.place, .memo, "Both are in the budget, so no category")
        desk.tab()
        desk.tab("50")
        desk.tab()
        XCTAssertEqual(desk.ledger.balance(of: desk.savings.id).cents, 5_000)

        desk.tab()
        desk.tab()
        desk.tab("brokerage")
        XCTAssertEqual(desk.editor.focus.place, .transferCategory)
        desk.tab("invest")
        desk.tab()
        desk.tab("70")
        desk.tab()
        let entry = try XCTUnwrap(desk.entries.last { $0.lines.contains { $0.account == desk.brokerage.id } })
        XCTAssertEqual(entry.lines.last, .both(desk.brokerage.id, desk.investing.id, Money(cents: 7_000)))

        // From the tracking side, the amount is typed the other way round and the lines stay the same.
        desk.editor.cancel()
        desk.editor.account = desk.brokerage.id
        desk.editor.beginEditing(.init(transaction: entry.id, account: desk.brokerage.id))
        XCTAssertEqual(desk.editor.text(at: .inflow), "70.00")
        XCTAssertEqual(desk.editor.text(at: .transferCategory), "Fake Investing")
        desk.editor.type("80", at: .inflow)
        desk.step { XCTAssertTrue(desk.editor.commit()) }
        let saved = desk.undo.undoActionName
        desk.editor.beginEditing(.init(transaction: entry.id, account: desk.brokerage.id))
        let before = desk.ledger
        XCTAssertTrue(desk.editor.commit(), "Outside an undo step, so this would stop the test if it saved")
        XCTAssertTrue(desk.ledger == before)
        XCTAssertEqual(desk.undo.undoActionName, saved)
        XCTAssertEqual(desk.ledger.balance(of: desk.brokerage.id).cents, 8_000)
        XCTAssertEqual(desk.ledger.balance(of: desk.checking.id).cents, -13_000)
    }

    func testSplits() throws {
        let desk = try Desk()
        desk.editor.beginNew()
        for text in ["2001-03-01", "Fake Store", "split", "", "100", ""] { desk.tab(text.isEmpty ? nil : text) }
        XCTAssertEqual(desk.editor.draft?.unassigned(.outAndIn)?.cents, -10_000)
        desk.tab("food")
        desk.tab("60")
        desk.tab()
        XCTAssertEqual(desk.entries.count, 0, "Not finished, so another line opens")
        XCTAssertEqual(desk.editor.draft?.parts.count, 2)
        XCTAssertFalse(desk.editor.commit())
        XCTAssertNotNil(desk.editor.problem)
        desk.tab("goods")
        desk.tab("40")
        desk.tab()
        let entry = try XCTUnwrap(desk.entries.first)
        XCTAssertEqual(entry.lines.map(\.amount.cents), [-10_000, 6_000, 4_000])

        desk.editor.cancel()
        desk.editor.beginEditing(.init(transaction: entry.id, account: desk.checking.id))
        XCTAssertEqual(desk.editor.draft?.parts.map(\.text), ["Fake Food", "Fake Home Goods"])
        desk.step { XCTAssertTrue(desk.editor.commit()) }
        XCTAssertEqual(desk.entries, [entry], "Saving without a change alters nothing")
    }

    func testEveryKindOfRowCanBeOpenedAndSavedUnchanged() throws {
        for columns in AmountColumns.allCases {
            let desk = try Desk()
            desk.columns = columns
            desk.ledger = try FakeDataGenerator(seed: 3).year(purchasesPerMonth: 2)
            desk.editor.account = nil
            let before = desk.ledger
            for row in before.register() {
                desk.editor.beginEditing(row.id)
                let draft = try XCTUnwrap(desk.editor.draft)
                let same = try draft.transaction(columns, near: CalendarDay("2001-01-01")!, today: CalendarDay("2001-01-01")!, enteredAt: .now, in: before)
                let old = try XCTUnwrap(before.transactions[row.id.transaction])
                XCTAssertEqual(Set(same.lines), Set(old.lines))
                XCTAssertEqual([same.payee, same.memo, same.date.text], [old.payee, old.memo, old.date.text])
                XCTAssertEqual(same.enteredAt, old.enteredAt)
            }
            desk.editor.cancel()
            XCTAssertTrue(desk.ledger == before)
        }
    }

    func testAnUncategorizedRowOpensWithAnEmptyCategory() throws {
        let desk = try Desk(), none = BudgetCategory.uncategorized.id
        try desk.ledger.add(LedgerTransaction(date: CalendarDay("2001-03-01")!, payee: "Fake Shop", account: desk.checking.id, splits: [Split(none, Money(cents: 500))]))
        let row = try XCTUnwrap(desk.ledger.register(for: desk.checking.id).first?.id)
        func category() -> RecordID<BudgetCategory>? { desk.entries.first?.lines.last?.category }

        desk.editor.beginEditing(row, at: .category)
        XCTAssertEqual(desk.editor.focus.place, .category)
        XCTAssertEqual(desk.editor.text(at: .category), "")
        XCTAssertFalse(desk.editor.suggestions.isEmpty, "Ready to choose from")
        XCTAssertNil(desk.editor.highlighted)
        XCTAssertTrue(desk.editor.leave())
        XCTAssertEqual(category(), none)

        // Something else can be fixed without choosing one.
        desk.editor.beginEditing(row)
        XCTAssertEqual(desk.editor.focus.place, .payee)
        desk.editor.type("Fake Nicer Name", at: .payee)
        desk.step { desk.editor.commit() }
        XCTAssertEqual(desk.entries.first?.payee, "Fake Nicer Name")
        XCTAssertEqual(category(), none)

        // But a half-typed name still needs finishing.
        desk.editor.beginEditing(row, at: .category)
        desk.editor.type("zzz", at: .category)
        XCTAssertFalse(desk.editor.commit())
        XCTAssertNotNil(desk.editor.problem)
        desk.editor.type("foo", at: .category)
        _ = desk.editor.command(.submit, at: .category)
        desk.step { desk.editor.commit() }
        XCTAssertEqual(category(), desk.food.id)
        XCTAssertNil(desk.editor.target)

        // One that has a category can't just lose it.
        desk.editor.beginEditing(row, at: .category)
        XCTAssertEqual(desk.editor.text(at: .category), "Fake Food")
        desk.editor.type("", at: .category)
        XCTAssertFalse(desk.editor.commit())
    }

    func testProblemsKeepTheRowOpen() throws {
        let desk = try Desk()
        desk.editor.beginNew()
        XCTAssertFalse(desk.editor.commit())
        XCTAssertEqual(desk.editor.focus.place, .category)
        let noSuchDay = "2001-02-30"
        for (place, bad) in [(EntryPlace.date, noSuchDay), (.outflow, "abc"), (.outflow, "-5")] {
            let good = desk.editor.text(at: place)
            desk.editor.type("Fake Food", at: .category)
            _ = desk.editor.command(.next, at: .category)
            desk.editor.type(bad, at: place)
            XCTAssertFalse(desk.editor.commit())
            XCTAssertEqual(desk.editor.focus.place, place)
            desk.editor.type(good, at: place)
        }
        desk.editor.type("5", at: .outflow)
        desk.editor.type("5", at: .inflow)
        XCTAssertFalse(desk.editor.leave(), "Both columns")
        desk.editor.type("", at: .inflow)
        desk.failSaving = true
        XCTAssertFalse(desk.editor.leave())
        XCTAssertEqual(desk.editor.problem, "The change couldn't be saved. Nothing was changed.")
        XCTAssertEqual(desk.editor.text(at: .outflow), "5", "What was typed is still there")
        desk.failSaving = false
        desk.step { XCTAssertTrue(desk.editor.leave()) }
        XCTAssertEqual(desk.entries.count, 1)
        XCTAssertNil(desk.editor.target)
        desk.editor.beginNew()
        XCTAssertTrue(desk.editor.leave(), "An untouched row just closes")
        XCTAssertEqual(desk.entries.count, 1)
    }

    func testANewCategoryFromTheRow() throws {
        let desk = try Desk()
        desk.editor.beginNew()
        desk.tab()
        desk.tab()
        desk.tab("Fake Pay")
        XCTAssertEqual(desk.editor.newCategory?.form.name, "Fake Pay", "Nothing matches, so Tab offers to add it")
        desk.editor.newCategory?.form.name = "fake food"
        desk.editor.addCategory()
        XCTAssertNotNil(desk.editor.newCategory?.form.problem)
        desk.editor.newCategory?.form.name = "Fake Pay"
        desk.editor.newCategory?.form.isIncome = true
        desk.editor.addCategory()
        XCTAssertNil(desk.editor.newCategory)
        XCTAssertEqual(desk.editor.focus.place, .memo)
        XCTAssertEqual(desk.ledger.categories.values.first { $0.name == "Fake Pay" }?.kind, .income)
        desk.editor.type("3", at: .inflow)
        desk.step { XCTAssertTrue(desk.editor.commit()) }
    }

    func testANestedCategoryFromTheRow() throws {
        let desk = try Desk()
        desk.editor.beginNew()
        desk.editor.focused(.category)
        desk.tab("Fake Snacks")
        desk.editor.newCategory?.form.parent = desk.food.id
        desk.editor.newCategory?.form.color = .gold
        desk.editor.addCategory()
        let snacks = try XCTUnwrap(desk.ledger.categories.values.first { $0.name == "Fake Snacks" })
        XCTAssertEqual(snacks.parent, desk.food.id)
        XCTAssertEqual(snacks.color, .gold)
        XCTAssertEqual(desk.editor.text(at: .category), "Fake Snacks")
        XCTAssertEqual(desk.editor.draft?.category(at: .category), snacks.id)
        XCTAssertNil(desk.editor.draft?.category(at: .memo))
        // A second one with that name elsewhere, so the box has to say which.
        desk.tab("")
        desk.editor.focused(.category)
        desk.editor.type("zzz", at: .category)
        XCTAssertNil(desk.editor.draft?.category(at: .category), "Half typed")
        desk.tab()
        desk.editor.newCategory?.form.name = "Fake Snacks"
        desk.editor.newCategory?.form.parent = desk.home.id
        desk.editor.addCategory()
        XCTAssertEqual(desk.editor.text(at: .category), "Fake Home Goods › Fake Snacks")
        desk.editor.focused(.category)
        desk.editor.type("home snacks", at: .category)
        XCTAssertEqual(desk.editor.suggestions.map(\.shown), ["Fake Home Goods › Fake Snacks", "+ New Category"])
        desk.editor.type("fake food", at: .category)
        XCTAssertEqual(desk.editor.suggestions.map(\.shown), ["Fake Food", "Fake Food › Fake Snacks", "+ New Category"])
    }

    func testAHiddenMemoIsOnlyOfferedWhenThereIsOne() throws {
        let desk = try Desk()
        desk.hidden = [.memo]
        for (memo, place) in [("", EntryPlace.outflow), ("Fake note", .memo)] {
            let entry = try LedgerTransaction(date: CalendarDay("2001-02-03")!, payee: "Fake Grocer", memo: memo, account: desk.checking.id,
                                              splits: [Split(desk.food.id, Money(cents: 100))])
            try desk.ledger.add(entry)
            desk.editor.beginEditing(.init(transaction: entry.id, account: desk.checking.id), at: .category)
            XCTAssertEqual(desk.editor.skipsMemo, memo.isEmpty)
            desk.tab()
            XCTAssertEqual(desk.editor.focus.place, place)
            // Clearing it doesn't take the box away.
            desk.editor.type("", at: .memo)
            XCTAssertEqual(desk.editor.skipsMemo, memo.isEmpty)
            desk.editor.cancel()
        }
        desk.hidden = []
        desk.editor.beginNew()
        XCTAssertFalse(desk.editor.skipsMemo)
    }

    func testSuggestions() throws {
        let desk = try Desk()
        desk.editor.beginNew()
        desk.editor.focused(.category)
        XCTAssertEqual(desk.editor.suggestions.map(\.name), [
            "Fake Food", "Fake Home Goods", "Fake Investing", "⇄ Fake Brokerage", "⇄ Fake Savings", "Split", "+ New Category"])
        XCTAssertNil(desk.editor.highlighted)
        for typed in ["transfer: fake sav", "⇄ Fake Sav", "sav"] {
            desk.editor.type(typed, at: .category)
            XCTAssertEqual(desk.editor.suggestions.map(\.name), ["⇄ Fake Savings", "+ New Category"], typed)
        }
        desk.editor.type("goo", at: .category)
        XCTAssertEqual(desk.editor.suggestions.map(\.name), ["Fake Home Goods", "+ New Category"])
        XCTAssertEqual(desk.editor.highlighted, 0)
        desk.editor.type("Fake Foodie", at: .payee)
        desk.editor.focused(.payee)
        XCTAssertNil(desk.editor.highlighted, "A new payee is never replaced by an old one")

        desk.editor.type("food", at: .category)
        _ = desk.editor.command(.next, at: .category)
        _ = desk.editor.command(.previous, at: .memo)
        XCTAssertEqual(desk.editor.focus.place, .category)
        XCTAssertEqual(desk.editor.suggestions, [], "Already chosen, so nothing opens")
        _ = desk.editor.command(.down, at: .category)
        XCTAssertEqual(desk.editor.suggestions.count, 7)
    }

    func testListKeys() throws {
        let desk = try Desk()
        for n in 1...3 {
            try desk.ledger.add(LedgerTransaction(date: CalendarDay(year: 2001, month: 1, day: n)!, payee: "Fake \(n)", account: desk.checking.id,
                                                  splits: [Split(desk.food.id, Money(cents: n))]))
        }
        func press(_ command: RegisterEditor.Command) { desk.step { _ = desk.editor.listCommand(command, rows: desk.ledger.register(for: desk.checking.id)) } }
        press(.down)
        press(.down)
        press(.delete)
        XCTAssertEqual(desk.entries.map(\.payee), ["Fake 1", "Fake 3"])
        XCTAssertEqual(desk.editor.selected?.transaction, desk.entries.first?.id, "The next one down is selected")
        press(.submit)
        XCTAssertEqual(desk.editor.text(at: .payee), "Fake 1")
    }

    func testTypedAmountsAndDates() {
        for (text, cents) in [("12", 1_200), ("1,234.5", 123_450), ("$.05", 5), (" -$3.20 ", -320), ("$-3", -300), ("−4", -400), ("0", 0), ("7.", 700)] {
            XCTAssertEqual(Money(typed: text)?.cents, cents, text)
        }
        for text in ["", ".", "$", "1.234", "1,5", "12,34", "1.2.3", "abc", "1e3", "٣", "10 5", "--1", "9999999999999"] { XCTAssertNil(Money(typed: text), text) }
        for cents in [0, 5, -5, 123_456, -100] { XCTAssertEqual(Money(typed: Money(cents: cents).plain)?.cents, cents) }

        let near = CalendarDay("2001-03-15")!
        let ways = [
            "2001-01-31",
            "1/31/2001",
            "1/31/01",
            "1/31",
            "01-31",
        ]
        for way in ways { XCTAssertEqual(DateStyle().date(typed: way, near: near)?.text, "2001-01-31", way) }
        XCTAssertEqual(DateStyle().date(typed: "7", near: near)?.text, "2001-03-07")
        let notDates = [
            "",
            "x",
            "2/30",
            "13/1",
            "1/2/3",
            "1//2",
            "1/31/200",
        ]
        for text in notDates { XCTAssertNil(DateStyle().date(typed: text, near: near), text) }
    }

    // MARK: Real key presses in the real screen

    private struct Host: View {
        @ObservedObject var editor: RegisterEditor
        let desk: () -> Ledger
        var body: some View {
            RegisterScreen(editor: editor, title: "Fake Checking", balance: .zero, rows: desk().register(for: editor.account),
                           longest: LongestAmounts(desk().register(for: editor.account)), ledger: desk(), matches: [:], search: "")
        }
    }
    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    /// The list runs under the sidebar, which once pushed the headings away from their columns.
    func testHeadingsStayOverTheirColumnsBesideASidebar() throws {
        struct Window: View {
            let editor: RegisterEditor
            let desk: () -> Ledger
            var body: some View {
                NavigationSplitView {
                    List { Text("Fake Checking") }.navigationSplitViewColumnWidth(250)
                } detail: {
                    Host(editor: editor, desk: desk)
                }
            }
        }
        let setting = ColumnChanges.settingName, saved = UserDefaults.standard.string(forKey: setting)
        defer { UserDefaults.standard.set(saved, forKey: setting) }
        for extra: CGFloat in [0, 700] {
            var changes = ColumnChanges()
            let normal = RegisterColumnWidths(width: 850, showsAccount: false, columns: .outAndIn)
            changes[normal.columns] = normal.dragging(.category, by: extra)
            UserDefaults.standard.set(changes.rawValue, forKey: setting)

            let desk = try Desk()
            let window = KeyWindow(contentRect: .init(x: 0, y: 0, width: 1100, height: 400), styleMask: [.titled, .fullSizeContentView], backing: .buffered,
                                   defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: Window(editor: desk.editor, desk: { desk.ledger }))
            window.setContentSize(.init(width: 1100, height: 400))
            func wait(_ seconds: Double = 0.3) { RunLoop.main.run(until: .now + seconds) }
            wait(0.6)
            func all<V: NSView>(_ kind: V.Type, in view: NSView) -> [V] { [view as? V].compactMap { $0 } + view.subviews.flatMap { all(kind, in: $0) } }
            func handles(_ view: NSView) -> [NSView] { (String(describing: type(of: view)) == "Handle" ? [view] : []) + view.subviews.flatMap(handles) }
            let root = try XCTUnwrap(window.contentView)
            desk.editor.beginNew()
            wait()
            func boxes() -> [NSRect] { all(EntryField.Box.self, in: root).map { $0.convert($0.bounds, to: root) }.sorted { $0.minX < $1.minX } }
            let list = try XCTUnwrap(all(EntryField.Box.self, in: root).first?.enclosingScrollView)
            let sidebar = list.contentInsets.left
            XCTAssertGreaterThan(sidebar, 200, "The list runs under the sidebar")
            XCTAssertGreaterThanOrEqual(boxes().first?.minX ?? 0, sidebar, "A new row opens with its date in view")

            func checkHeadings(_ edgeCount: Int) {
                // Date to Inflow. The balance has an edge but no box.
                let edges = handles(root).map { $0.convert($0.bounds, to: root).midX }.sorted().dropLast()
                XCTAssertEqual(edges.count, edgeCount)
                for (edge, box) in zip(edges.reversed(), boxes().reversed()) { XCTAssertEqual(edge, box.maxX + 8, accuracy: 8) }
            }
            checkHeadings(6)
            guard extra > 0 else { continue }
            list.contentView.scroll(to: .init(x: 300 - sidebar, y: 0))
            list.reflectScrolledClipView(list.contentView)
            wait()
            checkHeadings(4)
            window.contentView = nil
        }
    }

    func testScrollingSidewaysWithWideColumns() throws {
        let setting = ColumnChanges.settingName, saved = UserDefaults.standard.string(forKey: setting)
        defer { UserDefaults.standard.set(saved, forKey: setting) }
        var changes = ColumnChanges()
        let normal = RegisterColumnWidths(width: 1000, showsAccount: false, columns: .outAndIn)
        changes[normal.columns] = normal.dragging(.payee, by: 1_200)
        UserDefaults.standard.set(changes.rawValue, forKey: setting)

        let desk = try Desk()
        for n in 1...60 {
            try desk.ledger.add(LedgerTransaction(date: CalendarDay(year: 2001, month: 1 + n / 28, day: 1 + n % 28)!, payee: "Fake \(n)",
                                                  account: desk.checking.id, splits: [Split(desk.food.id, Money(cents: n))]))
        }
        let window = KeyWindow(contentRect: .init(x: 0, y: 0, width: 1000, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(editor: desk.editor, desk: { desk.ledger }))
        func wait(_ seconds: Double = 0.2) { RunLoop.main.run(until: .now + seconds) }
        wait(0.3)
        func all<V: NSView>(_ kind: V.Type, in view: NSView) -> [V] { [view as? V].compactMap { $0 } + view.subviews.flatMap { all(kind, in: $0) } }
        let root = try XCTUnwrap(window.contentView)
        let list = try XCTUnwrap(all(NSScrollView.self, in: root).first { ($0.documentView?.frame.width ?? 0) > 2_000 }, "Wider than the window")
        func x() -> CGFloat { list.contentView.bounds.minX }
        XCTAssertEqual(x(), 0, accuracy: 1)
        XCTAssertEqual(list.frame.width, 1000, accuracy: 1)

        // Tab reaches a box out of sight on the right, and it scrolls into view.
        desk.editor.beginNew()
        wait()
        for text in ["", "Fake Shop", "food", "", "", "20"] {
            desk.tab(text.isEmpty ? nil : text)
            wait(0.1)
            let box = try XCTUnwrap(all(EntryField.Box.self, in: root).first { $0.currentEditor() != nil })
            let place = box.convert(box.bounds, to: root)
            XCTAssertGreaterThanOrEqual(place.minX, -1)
            XCTAssertLessThanOrEqual(min(place.maxX, place.minX + 900), 1001, "Its start, when it is wider than the window")
        }
        XCTAssertEqual(x(), 0, accuracy: 30, "The next row starts back at its date")
        desk.editor.cancel()

        // Moving through the rows leaves the sideways position alone.
        list.contentView.scroll(to: .init(x: 500, y: 0))
        list.reflectScrolledClipView(list.contentView)
        wait()
        let rows = desk.ledger.register(for: desk.checking.id)
        XCTAssertGreaterThan(list.documentView?.frame.height ?? 0, CGFloat(rows.count) * 20, "Every row can be scrolled to")
        for (index, isBelow) in [(2, false), (50, true), (1, false)] {
            desk.editor.select(rows[index].id)
            wait()
            XCTAssertEqual(x(), 500, accuracy: 1)
            if isBelow { XCTAssertGreaterThan(list.contentView.bounds.minY, 500) } else { XCTAssertLessThan(list.contentView.bounds.minY, 100) }
        }
        // The headings moved too. Payee's edge is at its column's end, less the 500.
        func handles(_ view: NSView) -> [NSView] { (String(describing: type(of: view)) == "Handle" ? [view] : []) + view.subviews.flatMap(handles) }
        let edges = handles(root).map { $0.convert($0.bounds, to: root).midX }.sorted()
        let gaps = zip(edges, edges.dropFirst()).map { $1 - $0 }
        XCTAssertEqual(edges.count, 6, "The date's edge is out of sight")
        let balance = try XCTUnwrap(LongestAmounts(rows).widths(Theme())[.balance])
        XCTAssertEqual(gaps.last ?? 0, max(126, balance) + RegisterColumnWidths.gap, accuracy: 1)
        XCTAssertGreaterThan(edges[0], 700)
        window.contentView = nil
    }

    func testDraggingAColumnEdge() throws {
        let setting = ColumnChanges.settingName, saved = UserDefaults.standard.string(forKey: setting)
        UserDefaults.standard.removeObject(forKey: setting)
        defer { UserDefaults.standard.set(saved, forKey: setting) }
        let desk = try Desk()
        let window = KeyWindow(contentRect: .init(x: 0, y: 0, width: 1000, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(editor: desk.editor, desk: { desk.ledger }))
        func wait(_ seconds: Double = 0.1) { RunLoop.main.run(until: .now + seconds) }
        wait(0.3)
        func handles(_ view: NSView) -> [NSView] { (String(describing: type(of: view)) == "Handle" ? [view] : []) + view.subviews.flatMap(handles) }
        func edges() -> [CGFloat] { handles(window.contentView!).map { $0.convert($0.bounds, to: nil).midX }.sorted() }
        // A window that isn't showing doesn't pass clicks on, so they go straight to the view under the pointer.
        var pressed: NSView?
        func mouse(_ kind: NSEvent.EventType, _ x: CGFloat, clicks: Int = 1) {
            let y = handles(window.contentView!).first.map { $0.convert($0.bounds, to: nil).midY } ?? 0
            let event = NSEvent.mouseEvent(with: kind, location: .init(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            switch kind {
            case .leftMouseDown:
                let frame = window.contentView!.superview!
                pressed = frame.hitTest(frame.convert(event.locationInWindow, from: nil))
                pressed?.mouseDown(with: event)
            case .leftMouseDragged: pressed?.mouseDragged(with: event)
            default: pressed?.mouseUp(with: event)
            }
        }
        let before = edges()
        XCTAssertEqual(before.count, 7, "One after each of the seven columns")

        // The edge after Payee.
        mouse(.leftMouseDown, before[1])
        for step in 1...6 {
            mouse(.leftMouseDragged, before[1] + CGFloat(step) * 5)
            wait(0.02)
        }
        mouse(.leftMouseUp, before[1] + 30)
        wait()
        let after = edges()
        for (index, edge) in after.enumerated() { XCTAssertEqual(edge, before[index] + (index >= 1 ? 30 : 0), accuracy: 1) }
        XCTAssertNotNil(UserDefaults.standard.string(forKey: setting).flatMap(ColumnChanges.init), "Remembered for next time")

        for clicks in 1...2 {
            mouse(.leftMouseDown, after[1], clicks: clicks)
            mouse(.leftMouseUp, after[1], clicks: clicks)
        }
        wait()
        for (edge, old) in zip(edges(), before) { XCTAssertEqual(edge, old, accuracy: 1) }
        window.contentView = nil
    }

    func testTypingWithTheKeyboard() throws { try typeWithTheKeyboard(pause: 0.03) }

    /// Every key arrives before the screen has caught up with the last one.
    func testTypingFasterThanTheScreen() throws { try typeWithTheKeyboard(pause: 0) }

    private func typeWithTheKeyboard(pause: Double) throws {
        let desk = try Desk()
        let window = KeyWindow(contentRect: .init(x: 0, y: 0, width: 1000, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(editor: desk.editor, desk: { desk.ledger }))
        func wait(_ done: () -> Bool = { false }, _ seconds: Double = 0.03) {
            let end = Date.now.addingTimeInterval(seconds)
            while !done() && Date.now < end { RunLoop.main.run(until: .now + 0.01) }
        }
        func press(_ text: String, _ code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) {
            window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                                              context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
            if pause > 0 { wait({ false }, pause) }
        }
        func type(_ text: String) { for letter in text { press(String(letter)) } }
        func typing() -> Bool { window.firstResponder is NSTextView }
        wait({ false }, 0.3)
        desk.undo.groupsByEvent = true
        desk.editor.undoManager = desk.undo
        desk.editor.beginNew()
        wait(typing, 2)
        XCTAssertTrue(typing(), "The new row has the cursor")

        for (payee, cents) in [("Fake A", "10"), ("Fake B", "20"), ("Fake C", "30")] {
            press("\t", 48)
            type(payee)
            press("\t", 48)
            type("food")
            press("\t", 48)
            press("\t", 48)
            type(cents)
            press("\t", 48)
            press("\t", 48)
        }
        XCTAssertEqual(Set(desk.entries.map(\.payee)), ["Fake A", "Fake B", "Fake C"])
        XCTAssertEqual(desk.ledger.balance(of: desk.checking.id).cents, -6_000)

        // Command-Z takes back the typing first, then the last row saved.
        press("\t", 48)
        type("x")
        wait({ false }, 0.05)
        XCTAssertEqual(desk.editor.text(at: .payee), "x")
        func undo() {
            XCTAssertTrue(window.firstResponder?.tryToPerform(Selector(("undo:")), with: nil) == true)
            wait({ false }, 0.05)
        }
        undo()
        XCTAssertEqual(desk.editor.text(at: .payee), "")
        XCTAssertEqual(desk.entries.count, 3)
        // With no pauses at all, macOS counts every row as one step.
        if pause > 0 {
            undo()
            XCTAssertEqual(desk.entries.count, 2)
            XCTAssertEqual(desk.editor.target, .new)
        }
        press("\u{19}", 48, .shift)
        wait({ false }, 0.05)
        XCTAssertEqual(desk.editor.focus.place, .date)
        press("\u{1b}", 53)
        XCTAssertNil(desk.editor.target)
        wait({ !typing() }, 1)
        XCTAssertFalse(typing())

        // The list has the keys now.
        press("\u{F701}", 125, [.function, .numericPad])
        press("\r", 36)
        wait(typing, 1)
        XCTAssertTrue(typing(), "Return opens the selected row")
        type(" 2")
        press("\r", 36)
        wait({ false }, 0.05)
        XCTAssertEqual(desk.entries.filter { $0.payee.hasSuffix("2") }.count, 1)
        XCTAssertNil(desk.editor.target)
        window.contentView = nil
    }
}
