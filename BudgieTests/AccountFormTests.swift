import AppKit
import BudgieCore
import SwiftUI
import XCTest

final class AccountFormTests: XCTestCase {
    private let today = CalendarDay("2001-03-15")!

    /// Applies a form to a copy, the way the app saves.
    private func apply(_ form: AccountForm, to ledger: inout Ledger) throws -> LedgerStep? {
        var new = ledger
        let step = try form.apply(to: &new, today: today, enteredAt: .now)
        ledger = new
        return step
    }

    private func added(_ kind: Account.Kind, _ amount: String, to ledger: inout Ledger, name: String = "Fake Account") throws -> Account {
        var form = AccountForm(today: today, dates: .init())
        (form.name, form.kind, form.amount) = (name, kind, amount)
        XCTAssertNil(try apply(form, to: &ledger))
        return try XCTUnwrap(ledger.accounts.values.first { $0.name == name })
    }

    func testAddingEveryKind() throws {
        for kind in Account.Kind.allCases {
            var ledger = Ledger()
            let account = try added(kind, "1,250.5", to: &ledger)
            XCTAssertEqual(account.kind, kind)
            XCTAssertEqual(ledger.balance(of: account.id).cents, kind == .creditCard || kind == .loan ? -125_050 : 125_050)
            let entry = try XCTUnwrap(ledger.activeTransactions().first)
            XCTAssertEqual(entry.date, today)
            XCTAssertEqual(entry.lines.last?.category, BudgetCategory.openingBalance.id)
        }
        var ledger = Ledger()
        let empty = try added(.cash, " ", to: &ledger)
        XCTAssertEqual(ledger.balance(of: empty.id), .zero)
        XCTAssertEqual(ledger.activeTransactions().count, 1, "There is still a row to correct")
    }

    func testProblemsChangeNothing() throws {
        var ledger = Ledger()
        _ = try added(.checking, "5", to: &ledger)
        let before = ledger
        func refuses(_ change: (inout AccountForm) -> Void, line: UInt = #line) {
            var form = AccountForm(today: today, dates: .init())
            form.name = "Fake Second"
            change(&form)
            XCTAssertThrowsError(try apply(form, to: &ledger), line: line) { XCTAssertTrue($0 is AccountForm.Problem, line: line) }
            XCTAssertTrue(ledger == before, line: line)
        }
        refuses { $0.name = "  " }
        refuses { $0.name = "fake ACCOUNT " }
        refuses { $0.amount = "abc" }
        refuses { $0.date = "2/30" }
        refuses { $0.date = "2001-03-16" }
        refuses { ($0.kind, $0.amount) = (.creditCard, "-5") }
    }

    func testEditingAndUndo() throws {
        var ledger = Ledger()
        let account = try added(.checking, "5", to: &ledger)
        let before = ledger
        var form = AccountForm(editing: account, today: today, dates: .init())
        XCTAssertNil(try apply(form, to: &ledger), "Nothing changed")
        form.name = " Fake Renamed "
        form.isArchived = true
        let step = try XCTUnwrap(try apply(form, to: &ledger))
        let after = ledger
        XCTAssertEqual(ledger.accounts[account.id]?.name, "Fake Renamed")
        XCTAssertEqual(ledger.accounts[account.id]?.isArchived, true)
        XCTAssertEqual(ledger.accounts[account.id]?.kind, .checking)
        try step.undo(&ledger)
        XCTAssertTrue(ledger == before)
        try step.redo(&ledger)
        XCTAssertTrue(ledger == after)
    }

    /// Archiving is an undo step too, so an earlier edit can still be taken back afterwards.
    @MainActor func testUndoingPastAnArchivedAccount() throws {
        var ledger = Ledger()
        let old = try added(.checking, "5", to: &ledger, name: "Fake Old"), new = try added(.savings, "5", to: &ledger, name: "Fake New")
        let food = BudgetCategory(name: "Fake Food")
        try ledger.add(food)
        let entry = try LedgerTransaction(date: today, payee: "Fake Shop", account: old.id, splits: [Split(food.id, Money(cents: 9))])
        try ledger.add(entry)
        let day = today, undo = UndoManager()
        undo.groupsByEvent = false
        let editor = RegisterEditor(ledger: { ledger }, save: { try $0(&ledger) }, columns: { .outAndIn }, dates: { .init() }, today: { day }, report: { XCTFail($0) })
        editor.undoManager = undo
        let before = ledger

        editor.beginEditing(.init(transaction: entry.id, account: old.id))
        editor.type("Fake New", at: .account)
        editor.choose(.init(value: .account(new.id), name: "Fake New"))
        undo.beginUndoGrouping()
        XCTAssertTrue(editor.commit())
        undo.endUndoGrouping()
        XCTAssertEqual(ledger.transactions[entry.id]?.lines.first?.account, new.id)
        var form = AccountForm(editing: old, today: today, dates: .init())
        form.isArchived = true
        let step = try XCTUnwrap(try apply(form, to: &ledger))
        undo.beginUndoGrouping()
        editor.canUndo(step)
        undo.endUndoGrouping()
        undo.undo()
        undo.undo()
        XCTAssertTrue(ledger == before)
        undo.redo()
        undo.redo()
        XCTAssertEqual(ledger.accounts[old.id]?.isArchived, true)
    }

    /// The note and the dropdown are Mac views, so this checks the real form, not just the code for it.
    @MainActor func testTheTypeNoteAndDropdown() throws {
        for form in [AccountForm(today: today, dates: .init()), AccountForm(editing: Account(name: "Fake Savings", kind: .savings), today: today, dates: .init())] {
            var chosen = form
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 440, height: 420), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: AccountSheet(form: Binding { chosen } set: { chosen = $0 }, save: {}, cancel: {}))
            RunLoop.main.run(until: .now + 0.3)
            func all<V: NSView>(_ kind: V.Type, in view: NSView) -> [V] { [view as? V].compactMap { $0 } + view.subviews.flatMap { all(kind, in: $0) } }
            let root = try XCTUnwrap(window.contentView), frame = try XCTUnwrap(root.superview)

            let note = try XCTUnwrap(all(HoverArea.Area.self, in: root).first)
            XCTAssertTrue(note.note.text.contains("can't be changed"))
            XCTAssertGreaterThan(note.bounds.width, 15)
            XCTAssertFalse(note.trackingAreas.isEmpty)
            let middle = note.convert(CGPoint(x: note.bounds.midX, y: note.bounds.midY), to: nil)
            XCTAssertTrue(frame.hitTest(frame.convert(middle, from: nil)) === note, "Nothing covers it")

            // The note opens right above its icon, and closes again.
            let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                         context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            note.mouseDown(with: click)
            XCTAssertTrue(note.isShowing)
            XCTAssertGreaterThan(try XCTUnwrap(note.panel?.contentView).fittingSize.height, 30)
            note.hide()
            XCTAssertFalse(note.isShowing)
            XCTAssertEqual(window.childWindows ?? [], [])

            let menus = all(NSPopUpButton.self, in: root)
            XCTAssertEqual(menus.count, form.purpose == .add ? 1 : 0)
            if let menu = menus.first {
                XCTAssertEqual(menu.titleOfSelectedItem, "Checking")
                for item in menu.itemArray {
                    XCTAssertEqual(item.attributedTitle?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont, Theme().bodyField)
                }
                menu.select(menu.itemArray.first { $0.title == "Loan" })
                _ = menu.sendAction(menu.action, to: menu.target)
                XCTAssertEqual(chosen.kind, .loan)
            }
            window.contentView = nil
        }
    }

    func testUpdatingABalance() throws {
        var ledger = Ledger()
        let loan = try added(.loan, "900", to: &ledger)
        let checking = try added(.checking, "900", to: &ledger, name: "Fake Checking")
        XCTAssertNil(AccountForm(updatingBalanceOf: checking, today: today, dates: .init()))
        var form = try XCTUnwrap(AccountForm(updatingBalanceOf: loan, today: today, dates: .init()))
        XCTAssertThrowsError(try apply(form, to: &ledger), "A blank balance isn't zero")
        form.amount = "850"
        let step = try XCTUnwrap(try apply(form, to: &ledger))
        XCTAssertEqual(ledger.balance(of: loan.id).cents, -85_000)
        try step.undo(&ledger)
        XCTAssertEqual(ledger.balance(of: loan.id).cents, -90_000)
        try step.redo(&ledger)
        XCTAssertEqual(ledger.balance(of: loan.id).cents, -85_000)

        // A date that would throw off a balance already recorded, or one that hasn't come yet.
        let before = ledger
        for date in ["2001-03-14", "2001-03-16", "12/31"] {
            form.date = date
            XCTAssertThrowsError(try apply(form, to: &ledger), date) { XCTAssertTrue($0 is AccountForm.Problem) }
            XCTAssertTrue(ledger == before)
        }
        (form.date, form.amount) = (today.text, "800")
        _ = try apply(form, to: &ledger)
        XCTAssertEqual(ledger.balance(of: loan.id).cents, -80_000, "A second update on the same day is fine")
    }
}
