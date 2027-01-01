import AppKit
import BudgieCore
import SwiftUI
import XCTest

@MainActor
final class BudgetEditorTests: XCTestCase {
    /// A ledger with one parent, two categories inside it, a card, and some spending in two months.
    @MainActor
    private final class Desk {
        var ledger = Ledger()
        var steps: [LedgerStep] = []
        var fails = false
        let food = BudgetCategory(name: "Fake Food"), groceries: BudgetCategory, dining: BudgetCategory
        let checking = Account(name: "Fake Checking", kind: .checking), card = Account(name: "Fake Card", kind: .creditCard)
        private(set) lazy var editor: BudgetEditor = BudgetEditor(
            ledger: { self.ledger },
            save: { change in
                if self.fails { throw LedgerError.cannotHoldMoney }
                try change(&self.ledger)
                self.editor.refresh()
            },
            record: { self.steps.append($0) },
            begin: {
                self.ledger.resetBudget(from: BudgetMonth("2001-03")!)
                self.editor.refresh()
            },
            today: { CalendarDay("2001-03-10")! })

        init() throws {
            groceries = BudgetCategory(name: "Fake Groceries", parent: food.id)
            dining = BudgetCategory(name: "Fake Dining", parent: food.id)
            try ledger.add(checking)
            try ledger.add(card)
            for category in [food, groceries, dining] { try ledger.add(category) }
            try ledger.setOpeningBalance(of: checking.id, to: Money(cents: 100_000), on: CalendarDay("2001-01-01")!)
            ledger.resetBudget(from: BudgetMonth("2001-01")!)
            try spend("2001-02-03", checking, food, 1_000)
            try spend("2001-02-04", checking, groceries, 2_000)
            try spend("2001-02-05", card, dining, 3_000)
        }

        func spend(_ date: String, _ account: Account, _ category: BudgetCategory, _ cents: Int) throws {
            try ledger.add(LedgerTransaction(date: CalendarDay(date)!, payee: "Fake Shop", account: account.id, splits: [Split(category.id, Money(cents: cents))]))
        }

        func slot(_ category: BudgetCategory, _ month: String = "2001-03") -> BudgetSlot { BudgetSlot(.category(category.id), BudgetMonth(month)!) }
        func line(_ id: BudgetSheet.Line.ID) -> BudgetSheet.Line? { editor.sheet.flatMap { ($0.categories + $0.cards).first { $0.id == id } } }
    }

    // MARK: What is listed

    func testAParentShowsItsTotalAndItsOwnMoney() throws {
        let desk = try Desk()
        for (category, cents) in [(desk.food, 500), (desk.groceries, 2_500), (desk.dining, 1_000)] {
            try desk.ledger.assign(Money(cents: cents), to: desk.slot(category, "2001-02"))
        }
        desk.editor.choose(.threeMonths)
        XCTAssertEqual(desk.editor.sheet?.columns.map(\.month?.text), ["2001-01", "2001-02", "2001-03"])
        XCTAssertEqual(desk.editor.sheet?.categories.map(\.name), ["Fake Food", "Fake Dining", "Fake Groceries", "Other"])
        XCTAssertEqual(desk.editor.sheet?.categories.map(\.depth), [0, 1, 1, 1])
        let total = try XCTUnwrap(desk.line(.total(desk.food.id))), own = try XCTUnwrap(desk.line(.category(desk.food.id)))
        XCTAssertEqual(total.amounts[1], .init(assigned: Money(cents: 4_000), spent: Money(cents: 6_000), available: Money(cents: -2_000)))
        XCTAssertEqual(own.amounts[1], .init(assigned: Money(cents: 500), spent: Money(cents: 1_000), available: Money(cents: -500)))
        XCTAssertNil(total.target)
        XCTAssertEqual(own.target, .category(desk.food.id))
    }

    func testOnlyUsedArchivedCategoriesAreListed() throws {
        let desk = try Desk()
        let unused = BudgetCategory(name: "Fake Unused", parent: desk.food.id)
        try desk.ledger.add(unused)
        try desk.ledger.setArchived(true, desk.food.id)
        desk.editor.choose(.threeMonths)
        XCTAssertEqual(desk.editor.sheet?.categories.map(\.name), ["Fake Food", "Fake Dining", "Fake Groceries", "Other"])
        desk.editor.choose(.month)
        XCTAssertEqual(desk.editor.sheet?.categories.count, 0, "Nothing is left in March")
    }

    func testOtherIsListedOnlyWhenUsedOrHoldingMoney() throws {
        let desk = try Desk(), other = BudgetSheet.Line.ID.category(desk.food.id)
        desk.editor.refresh()
        XCTAssertNil(desk.line(other), "Nothing in March")
        desk.editor.choose(.threeMonths)
        XCTAssertNotNil(desk.line(other), "Used in February")
        desk.editor.choose(.month)
        // Used, even though it comes to nothing.
        try desk.spend("2001-03-02", desk.checking, desk.food, 400)
        try desk.spend("2001-03-03", desk.checking, desk.food, -400)
        desk.editor.refresh()
        XCTAssertEqual(desk.line(other)?.fullName, "Fake Food, Other")
        desk.editor.goForward()
        XCTAssertNil(desk.line(other))
        try desk.ledger.assign(Money(cents: 100), to: desk.slot(desk.food))
        desk.editor.refresh()
        XCTAssertNotNil(desk.line(other), "Money is left from March")
    }

    func testMonthsBeforeTheBudgetShowOnlySpending() throws {
        let desk = try Desk()
        desk.ledger.resetBudget(from: BudgetMonth("2001-03")!)
        desk.editor.choose(.threeMonths)
        XCTAssertEqual(desk.editor.sheet?.columns.map(\.isBudgeted), [false, false, true])
        XCTAssertEqual(desk.line(.total(desk.food.id))?.amounts, [.init(), .init(spent: Money(cents: 6_000)), .init()])
        XCTAssertEqual(desk.editor.sheet?.slots(in: BudgetMonth("2001-02")!), [])
        XCTAssertFalse(desk.editor.canGoBack)
    }

    func testMonthsCanBeAddedUp() throws {
        let desk = try Desk(), editor = desk.editor
        try desk.ledger.assign(Money(cents: 2_500), to: desk.slot(desk.groceries, "2001-02"))
        for (month, cents) in [("2001-03", 1_000), ("2001-06", 700)] { try desk.ledger.assign(Money(cents: cents), to: desk.slot(desk.groceries, month)) }
        editor.choose(.year)
        editor.addUp(true)
        XCTAssertEqual(editor.sheet?.columns.count, 1)
        XCTAssertEqual(editor.sheet?.availableAsOf, BudgetMonth("2001-03"))
        XCTAssertEqual(desk.line(.category(desk.groceries.id))?.amounts,
                       [.init(assigned: Money(cents: 4_200), spent: Money(cents: 2_000), available: Money(cents: 1_500))])
        XCTAssertEqual(editor.sheet?.slots(in: editor.thisMonth), [], "A total can't be typed into")
        editor.choose(.month)
        XCTAssertNil(editor.sheet?.availableAsOf, "One month is never added up")
        XCTAssertFalse(editor.sheet?.slots(in: editor.thisMonth).isEmpty ?? true)
    }

    func testUncategorizedIsListedUntilSorted() throws {
        let desk = try Desk(), unsorted = BudgetCategory.uncategorized
        desk.editor.refresh()
        XCTAssertNil(desk.line(.category(unsorted.id)))
        try desk.spend("2001-03-02", desk.checking, unsorted, 700)
        desk.editor.refresh()
        XCTAssertEqual(desk.editor.sheet?.categories.first?.id, .category(unsorted.id))
        XCTAssertEqual(desk.editor.sheet?.categories.first?.amounts.first?.available, Money(cents: -700))
        XCTAssertNil(desk.editor.sheet?.categories.first?.target)
    }

    func testACardSaysWhatItIsShort() throws {
        let desk = try Desk()
        desk.editor.refresh()
        XCTAssertEqual(desk.line(.card(desk.card.id))?.shortfall, Money(cents: 3_000))
        try desk.ledger.assign(Money(cents: 3_000), to: BudgetSlot(.card(desk.card.id), BudgetMonth("2001-03")!))
        desk.editor.refresh()
        XCTAssertEqual(desk.line(.card(desk.card.id))?.shortfall, .zero)
    }

    func testATotalUsesOneMonthForACardsMoneyAndItsWarning() throws {
        let desk = try Desk(), editor = desk.editor
        try desk.ledger.assign(Money(cents: 3_000), to: BudgetSlot(.card(desk.card.id), BudgetMonth("2001-06")!))
        editor.choose(.year)
        XCTAssertEqual(desk.line(.card(desk.card.id))?.shortfall, .zero, "Covered by the end of the year")
        editor.addUp(true)
        XCTAssertEqual(desk.line(.card(desk.card.id))?.amounts.first?.available, .zero)
        XCTAssertEqual(desk.line(.card(desk.card.id))?.shortfall, Money(cents: 3_000))
    }

    func testReadyToAssignIsAlwaysTodays() throws {
        let desk = try Desk()
        desk.editor.refresh()
        let ready = desk.editor.sheet?.readyToAssign
        XCTAssertEqual(ready, Money(cents: 97_000), "February's cash overspending is taken off")
        desk.editor.goBack()
        XCTAssertEqual(desk.editor.sheet?.readyToAssign, ready)
        desk.editor.goToNow()
        desk.editor.goForward()
        XCTAssertEqual(desk.editor.month.text, "2001-04")
        desk.editor.edit(desk.slot(desk.dining, "2001-04"))
        desk.editor.type("70")
        XCTAssertTrue(desk.editor.leave())
        XCTAssertEqual(desk.editor.sheet?.readyToAssign, Money(cents: 90_000))
    }

    // MARK: Months

    func testMonthsStopAtTheStartAndAYearAhead() throws {
        let desk = try Desk(), editor = desk.editor
        editor.refresh()
        XCTAssertEqual(editor.title, "March 2001")
        editor.choose(.twelveMonths)
        XCTAssertTrue(editor.title.hasSuffix(" – March 2001"))
        XCTAssertEqual(editor.sheet?.columns.count, 12)
        XCTAssertFalse(editor.canGoBack)
        editor.choose(.year)
        XCTAssertEqual(editor.title, "2001")
        XCTAssertEqual(editor.sheet?.columns.count, 12)
        XCTAssertFalse(editor.canGoBack)
        editor.goForward()
        XCTAssertEqual(editor.title, "2002")
        XCTAssertFalse(editor.canGoForward)
        editor.choose(.year)
        XCTAssertEqual(editor.title, "2001", "This year is always this one")
        editor.choose(.month)
        for _ in 1...5 { editor.goBack() }
        XCTAssertEqual(editor.month.text, "2001-01")
        for _ in 1...20 { editor.goForward() }
        XCTAssertEqual(editor.month.text, "2002-03")
    }

    func testABudgetCanBeStarted() throws {
        let desk = try Desk()
        desk.ledger = Ledger()
        desk.editor.refresh()
        XCTAssertNil(desk.editor.sheet)
        desk.editor.start()
        XCTAssertEqual(desk.editor.sheet?.columns, [.init(month: BudgetMonth("2001-03")!, isBudgeted: true)])
    }

    // MARK: Assigning

    func testTypingAndMovingThroughTheBoxes() throws {
        let desk = try Desk(), editor = desk.editor
        editor.refresh()
        editor.edit(desk.slot(desk.dining))
        XCTAssertEqual(editor.text, "")
        editor.type("$1,200.5")
        XCTAssertTrue(editor.command(.next))
        XCTAssertEqual(desk.ledger.assigned[desk.slot(desk.dining)], Money(cents: 120_050))
        XCTAssertEqual(editor.open, desk.slot(desk.groceries))
        XCTAssertTrue(editor.command(.previous))
        XCTAssertEqual(editor.text, "1200.50")
        editor.type("")
        XCTAssertTrue(editor.command(.submit))
        XCTAssertNil(editor.open)
        XCTAssertEqual(desk.ledger.assigned[desk.slot(desk.dining)], .zero)
        XCTAssertEqual(desk.steps.count, 2)
        editor.edit(desk.slot(desk.dining))
        editor.type("9")
        XCTAssertTrue(editor.command(.cancel))
        XCTAssertEqual(desk.ledger.assigned[desk.slot(desk.dining)], .zero)
    }

    func testAnAmountThatCannotBeUsedStaysOpen() throws {
        let desk = try Desk(), editor = desk.editor
        editor.refresh()
        editor.edit(desk.slot(desk.dining))
        editor.type("ten")
        XCTAssertFalse(editor.leave())
        editor.goBack()
        XCTAssertEqual(editor.month.text, "2001-03")
        XCTAssertNotNil(editor.problem)
        editor.type("10")
        XCTAssertNil(editor.problem)
        desk.fails = true
        XCTAssertFalse(editor.leave())
        XCTAssertEqual(editor.text, "10")
        XCTAssertTrue(desk.steps.isEmpty)
    }

    func testAStepCanBeUndoneAndRedone() throws {
        let desk = try Desk(), editor = desk.editor, slot = desk.slot(desk.dining)
        editor.refresh()
        editor.edit(slot)
        editor.type("10")
        XCTAssertTrue(editor.leave())
        editor.edit(slot)
        try desk.steps[0].undo(&desk.ledger)
        editor.refresh()
        XCTAssertEqual(editor.text, "", "An open box shows the amount after undo")
        try desk.steps[0].redo(&desk.ledger)
        XCTAssertEqual(desk.ledger.assigned[slot], Money(cents: 1_000))
    }

    func testAnEarlierMonthAsksFirst() throws {
        let desk = try Desk(), editor = desk.editor, slot = desk.slot(desk.dining, "2001-02")
        editor.refresh()
        editor.goBack()
        editor.edit(slot)
        editor.type("40")
        XCTAssertFalse(editor.command(.next) && editor.confirming == nil)
        XCTAssertNil(desk.ledger.assigned[slot], "Nothing changes before the yes")
        let change = try XCTUnwrap(editor.confirming)
        XCTAssertEqual(change.message, """
            Fake Dining, assigned: $0.00 → $40.00

            In March 2001:
            Ready to Assign: $970.00 → $930.00
            Fake Dining available: $0.00 → $10.00
            Fake Card available: $0.00 → $30.00
            """)
        editor.confirm(change)
        XCTAssertEqual(desk.ledger.assigned[slot], Money(cents: 4_000))
        XCTAssertEqual(editor.sheet?.readyToAssign, Money(cents: 93_000))
        XCTAssertEqual(editor.open, desk.slot(desk.groceries, "2001-02"))
        XCTAssertEqual(desk.steps.count, 1)
    }

    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    func testRealKeysTypeAndMoveOn() throws {
        let desk = try Desk(), editor = desk.editor
        editor.refresh()
        let window = KeyWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 180), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: BudgetScreen(editor: editor))
        window.setContentSize(.init(width: 900, height: 180))
        func wait() { RunLoop.main.run(until: .now + 0.3) }
        func typing() throws -> NSTextView { try XCTUnwrap(window.firstResponder as? NSTextView) }
        wait()
        editor.edit(desk.slot(desk.dining))
        wait()
        try typing().insertText("12", replacementRange: NSRange(location: NSNotFound, length: 0))
        try typing().doCommand(by: #selector(NSResponder.insertTab(_:)))
        wait()
        XCTAssertEqual(desk.ledger.assigned[desk.slot(desk.dining)], Money(cents: 1_200))
        try typing().insertText("3.5", replacementRange: NSRange(location: NSNotFound, length: 0))
        try typing().doCommand(by: #selector(NSResponder.moveDown(_:)))
        wait()
        XCTAssertEqual(desk.ledger.assigned[desk.slot(desk.groceries)], Money(cents: 350))
        // The card is the last box, below the bottom of this small window.
        XCTAssertEqual(editor.open?.target, .card(desk.card.id))
        let box = try XCTUnwrap((try typing().delegate as? NSView))
        XCTAssertFalse(box.visibleRect.isEmpty)
        try typing().doCommand(by: #selector(NSResponder.insertNewline(_:)))
        wait()
        XCTAssertNil(editor.open)
    }

    // MARK: Layout

    func testColumnsShareTheRoomThenScroll() {
        let one = BudgetWidths(months: 1, visible: 820, longest: 80, scale: 1)
        XCTAssertLessThanOrEqual(one.total, 820)
        XCTAssertGreaterThan(one.amount, 80)
        let many = BudgetWidths(months: 12, visible: 820, longest: 80, scale: 1)
        XCTAssertEqual(many.amount, 80)
        XCTAssertGreaterThan(many.total, 820)
    }
}
