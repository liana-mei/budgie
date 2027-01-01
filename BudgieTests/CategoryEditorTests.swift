import BudgieCore
import XCTest

@MainActor
final class CategoryEditorTests: XCTestCase {
    /// A ledger in memory with both editors, sharing one undo list as they do in the app.
    @MainActor private final class Desk {
        var ledger = Ledger()
        let undo = UndoManager()
        /// Makes the next save fail after the change is worked out, as a full disk would.
        var failsNextSave = false
        var problems: [String] = []
        let food = BudgetCategory(name: "Fake Food"), home = BudgetCategory(name: "Fake Home"), fun = BudgetCategory(name: "Fake Fun")
        let pay = BudgetCategory(name: "Fake Pay", isIncome: true)
        lazy var groceries = BudgetCategory(name: "Fake Groceries", parent: food.id)

        lazy var register = RegisterEditor(ledger: { self.ledger }, save: { try self.save($0) }, columns: { .outAndIn }, dates: { .init() },
                                           today: { CalendarDay("2001-03-15")! }, report: { self.problems.append($0) })
        lazy var editor = CategoryEditor(ledger: { self.ledger }, save: { try self.save($0) }, record: { self.register.canUndo($0) })

        init() throws {
            for category in [food, home, fun, pay, groceries] { try ledger.add(category) }
            undo.groupsByEvent = false
            register.undoManager = undo
        }
        private func save(_ change: (inout Ledger) throws -> Void) throws {
            defer { editor.refresh() }
            var new = ledger
            try change(&new)
            if failsNextSave {
                failsNextSave = false
                throw CocoaError(.fileWriteOutOfSpace)
            }
            ledger = new
        }
        func step(_ work: () -> Void) {
            undo.beginUndoGrouping()
            work()
            undo.endUndoGrouping()
        }
        var paths: [String] { CategoryRows(ledger.categoryTree()).order.map(\.path) }
    }

    func testEveryChangeCanBeUndoneAndRedone() throws {
        let desk = try Desk(), editor = desk.editor
        var states = [desk.ledger]
        func did(_ work: () -> Void, line: UInt = #line) {
            desk.step(work)
            XCTAssertNil(editor.problem, line: line)
            XCTAssertFalse(desk.ledger == states.last, line: line)
            states.append(desk.ledger)
        }
        editor.select(desk.groceries.id)
        did { editor.type(" Fake Market "); editor.saveName() }
        XCTAssertEqual(desk.ledger.categories[desk.groceries.id]?.name, "Fake Market")
        did { editor.setColor(.sky) }
        did { editor.setParent(desk.home.id) }
        did { editor.move(desk.home.id, by: -1) }
        did { editor.archive(desk.home.id); editor.confirmArchive() }
        did { editor.unarchive(desk.groceries.id) }
        for state in states.dropLast().reversed() {
            desk.undo.undo()
            XCTAssertTrue(desk.ledger == state)
        }
        XCTAssertEqual(editor.name, "Fake Groceries", "The box follows an undo")
        for state in states.dropFirst() {
            desk.undo.redo()
            XCTAssertTrue(desk.ledger == state)
        }
    }

    func testNames() throws {
        let desk = try Desk(), editor = desk.editor
        editor.select(desk.home.id)
        for bad in ["", "  ", "fake food"] {
            editor.type(bad)
            XCTAssertFalse(editor.saveName())
            XCTAssertNotNil(editor.problem)
            editor.select(desk.fun.id)
            XCTAssertEqual(editor.selected, desk.home.id, "Stays until the name is fixed")
        }
        editor.type("Fake Groceries")
        desk.step { editor.select(desk.fun.id) }
        XCTAssertEqual(desk.ledger.categories[desk.home.id]?.name, "Fake Groceries", "Fine in another place, and saved on leaving")
        XCTAssertEqual(editor.selected, desk.fun.id)
        // Moving it beside the other one is refused.
        editor.select(desk.home.id)
        editor.setParent(desk.food.id)
        XCTAssertNotNil(editor.problem)
        XCTAssertNil(desk.ledger.categories[desk.home.id]?.parent)
        editor.type("Fake Typing")
        editor.cancelTyping()
        XCTAssertEqual(editor.name, "Fake Groceries")
        XCTAssertNil(editor.problem)
    }

    func testArchivingAsksOnlyWhenOthersGoToo() throws {
        let desk = try Desk(), editor = desk.editor
        desk.step { editor.archive(desk.fun.id) }
        XCTAssertNil(editor.archiving)
        XCTAssertEqual(desk.ledger.categories[desk.fun.id]?.isArchived, true)
        editor.archive(desk.food.id)
        XCTAssertEqual(editor.archiving, desk.food.id)
        XCTAssertEqual(editor.count(inside: desk.food.id), 1)
        XCTAssertEqual(desk.ledger.categories[desk.food.id]?.isArchived, false, "Waits for an answer")
        desk.step { editor.confirmArchive() }
        XCTAssertEqual(desk.ledger.categories[desk.groceries.id]?.isArchived, true)
        XCTAssertEqual(desk.paths, ["Fake Home", "Fake Pay", "Fake Food", "Fake Food › Fake Groceries", "Fake Fun"])
    }

    func testDragging() throws {
        func result(_ dragged: (Desk) -> BudgetCategory, _ over: (Desk) -> BudgetCategory, _ height: Double) throws -> [String]? {
            let desk = try Desk()
            desk.editor.beginDragging(dragged(desk).id)
            guard desk.editor.drag(over: over(desk).id, at: height, of: 28) else {
                XCTAssertNil(desk.editor.spot)
                XCTAssertFalse(desk.editor.drop())
                return nil
            }
            desk.step { XCTAssertTrue(desk.editor.drop()) }
            XCTAssertNil(desk.editor.spot)
            XCTAssertNil(desk.editor.dragged)
            return desk.paths.filter { $0 != "Fake Pay" }
        }
        let (top, middle, bottom) = (2.0, 14.0, 26.0)
        XCTAssertEqual(try result(\.home, \.food, top), ["Fake Home", "Fake Food", "Fake Food › Fake Groceries", "Fake Fun"])
        XCTAssertEqual(try result(\.home, \.fun, middle), ["Fake Food", "Fake Food › Fake Groceries", "Fake Fun", "Fake Fun › Fake Home"])
        XCTAssertEqual(try result(\.home, \.food, bottom), ["Fake Food", "Fake Food › Fake Home", "Fake Food › Fake Groceries", "Fake Fun"])
        XCTAssertEqual(try result(\.food, \.home, bottom), ["Fake Fun", "Fake Home", "Fake Food", "Fake Food › Fake Groceries"])
        XCTAssertEqual(try result(\.groceries, \.fun, bottom), ["Fake Food", "Fake Fun", "Fake Groceries", "Fake Home"])
        for height in [top, middle, bottom] {
            XCTAssertNil(try result(\.food, \.food, height), "Onto itself")
            XCTAssertNil(try result(\.food, \.groceries, height), "Into itself")
            XCTAssertNil(try result(\.food, \.pay, height), "Into the other kind")
        }
    }

    func testDraggingFindsTheRowAtEveryTextSize() throws {
        let desk = try Desk()
        for size in TextSize.allCases {
            let theme = ThemeChoice.grey.theme(size), rows = CategoryRows(desk.ledger.categoryTree(), scale: theme.scale)
            XCTAssertEqual(rows.rowHeight, theme.scaled(28), "As tall as it is drawn")
            var top = 0.0
            for group in rows.groups {
                top += rows.headingHeight
                for place in group.places {
                    for part in [0.1, 0.5, 0.9] {
                        let found = rows.inUse(at: top + rows.rowHeight * part)
                        XCTAssertEqual(found?.id, place.id)
                        XCTAssertEqual(found?.height ?? 0, rows.rowHeight * part, accuracy: 0.001)
                    }
                    top += rows.rowHeight
                }
            }
        }
    }

    func testDraggingByPointer() throws {
        let desk = try Desk(), editor = desk.editor
        // Spending: Food, Groceries, Fun, Home. Income: Pay. Then an archived one.
        try desk.ledger.add(BudgetCategory(name: "Fake Old", isArchived: true))
        let rows = CategoryRows(desk.ledger.categoryTree())
        func middle(_ row: Int, _ headings: Int) -> CGPoint { CGPoint(x: 50, y: 44 * headings + 28 * row + 14) }
        XCTAssertEqual(rows.inUse(at: 44)?.id, desk.food.id)
        XCTAssertEqual(rows.inUse(at: middle(3, 1).y)?.id, desk.home.id)
        XCTAssertEqual(rows.inUse(at: middle(4, 2).y)?.id, desk.pay.id)
        for outside in [-5, 10, 160, 250, 9_000] as [Double] { XCTAssertNil(rows.inUse(at: outside), "\(outside)") }

        editor.drag(from: middle(3, 1), to: middle(2, 1), width: 400, in: rows)
        XCTAssertEqual(editor.spot, .inside(desk.fun.id))
        editor.drag(from: middle(3, 1), to: CGPoint(x: 500, y: 110), width: 400, in: rows)
        XCTAssertNil(editor.spot, "Outside the list")
        XCTAssertFalse(editor.drop())
        XCTAssertNil(editor.dragged, "Letting go anywhere ends the drag")

        // The last drag never ended, and the next starts on a heading.
        editor.drag(from: middle(3, 1), to: middle(2, 1), width: 400, in: rows)
        editor.drag(from: CGPoint(x: 50, y: 10), to: middle(2, 1), width: 400, in: rows)
        XCTAssertNil(editor.dragged)
        XCTAssertFalse(editor.drop())

        editor.drag(from: middle(3, 1), to: CGPoint(x: 50, y: 70), width: 400, in: rows)
        XCTAssertEqual(editor.spot, .after(desk.food.id))
        XCTAssertTrue(editor.isFirstInside(desk.food.id), "The line is indented, because it lands inside")
        editor.drag(from: middle(3, 1), to: CGPoint(x: 50, y: 98), width: 400, in: rows)
        XCTAssertFalse(editor.isFirstInside(desk.groceries.id))
        editor.reset()
        XCTAssertNil(editor.dragged)

        // Scrolled down by two rows, then by one more with the button still held.
        editor.lifted.listTop = -56
        editor.drag(from: CGPoint(x: 50, y: 80), to: CGPoint(x: 65, y: 60), width: 400, in: rows)
        XCTAssertEqual(editor.dragged, desk.home.id)
        XCTAssertEqual(editor.spot, .inside(desk.fun.id))
        XCTAssertEqual(editor.lifted.place, CGPoint(x: 15, y: 60 - 8), "Stays where it was picked up, 8 down the row")
        editor.lifted.listTop = -84
        editor.drag(from: CGPoint(x: 50, y: 80), to: CGPoint(x: 50, y: 30), width: 400, in: rows)
        XCTAssertEqual(editor.dragged, desk.home.id, "Scrolling doesn't pick up another one")
        XCTAssertEqual(editor.spot, .inside(desk.fun.id))

        // Going somewhere else ends it, and the rest of that drag does nothing.
        editor.lifted.listTop = -56
        XCTAssertTrue(editor.leave())
        XCTAssertNil(editor.dragged)
        XCTAssertNil(editor.spot)
        editor.drag(from: CGPoint(x: 50, y: 80), to: CGPoint(x: 50, y: 30), width: 400, in: rows)
        XCTAssertNil(editor.dragged)
        XCTAssertFalse(editor.drop())
        editor.drag(from: CGPoint(x: 50, y: 80), to: CGPoint(x: 50, y: 30), width: 400, in: rows)
        XCTAssertEqual(editor.dragged, desk.home.id, "The same starting point works again once it is let go")
        XCTAssertNotNil(editor.spot)
        editor.reset()

        // Starts on a heading, then the list scrolls a row under that point.
        editor.lifted.listTop = 0
        editor.drag(from: CGPoint(x: 50, y: 20), to: CGPoint(x: 50, y: 110), width: 400, in: rows)
        editor.lifted.listTop = -56
        editor.drag(from: CGPoint(x: 50, y: 20), to: CGPoint(x: 50, y: 60), width: 400, in: rows)
        XCTAssertNil(editor.dragged)
        XCTAssertFalse(editor.drop())
    }

    /// Undo must never be refused, because that blocks every step before it.
    func testUndoAcrossArchivingAndTransactions() throws {
        for archivesAccount in [false, true] {
            let desk = try Desk()
            let cash = Account(name: "Fake Cash", kind: .checking), card = Account(name: "Fake Card", kind: .creditCard)
            for account in [cash, card] { try desk.ledger.add(account) }
            let entry = try LedgerTransaction(date: CalendarDay("2001-01-15")!, payee: "Fake Shop", account: cash.id, splits: [Split(desk.fun.id, Money(cents: 5))])
            try desk.ledger.add(entry)
            let start = desk.ledger
            if archivesAccount {
                desk.step {
                    try? desk.ledger.setArchived(true, cash.id)
                    desk.register.canUndo(LedgerStep(name: "Change Account") { try $0.setArchived(false, cash.id) } redo: { try $0.setArchived(true, cash.id) })
                }
            } else {
                desk.step { desk.editor.archive(desk.fun.id) }
            }
            desk.register.beginEditing(.init(transaction: entry.id, account: cash.id))
            desk.register.focused(archivesAccount ? .account : .category)
            desk.register.type(archivesAccount ? "Fake Card" : "Fake Home", at: archivesAccount ? .account : .category)
            _ = desk.register.command(.next, at: archivesAccount ? .account : .category)
            desk.step { XCTAssertTrue(desk.register.commit()) }
            let end = desk.ledger
            XCTAssertFalse(end.transactions == start.transactions)
            for _ in 1...2 {
                desk.undo.undo()
                desk.undo.undo()
                XCTAssertTrue(desk.ledger == start)
                desk.undo.redo()
                desk.undo.redo()
                XCTAssertTrue(desk.ledger == end)
            }
            XCTAssertEqual(desk.problems, [])
        }
    }

    func testRedoBringsBackOnesAddedSince() throws {
        let desk = try Desk(), editor = desk.editor
        let cash = Account(name: "Fake Cash", kind: .checking)
        try desk.ledger.add(cash)
        let entry = try LedgerTransaction(date: CalendarDay("2001-01-15")!, payee: "Fake Shop", account: cash.id, splits: [Split(desk.home.id, Money(cents: 5))])
        try desk.ledger.add(entry)
        try desk.ledger.setArchived(true, desk.food.id)
        desk.step { editor.unarchive(desk.food.id) }
        editor.new = CategoryForm(name: "Fake Snacks", parent: desk.food.id)
        editor.addNew()
        let snacks = try XCTUnwrap(editor.selected)
        desk.register.beginEditing(.init(transaction: entry.id, account: cash.id))
        desk.register.focused(.category)
        desk.register.type("Fake Snacks", at: .category)
        _ = desk.register.command(.next, at: .category)
        desk.step { XCTAssertTrue(desk.register.commit()) }
        let end = desk.ledger
        for _ in 1...2 {
            desk.undo.undo()
            desk.undo.undo()
            XCTAssertEqual(desk.ledger.categories[snacks]?.isArchived, true)
            desk.undo.redo()
            desk.undo.redo()
            XCTAssertTrue(desk.ledger == end)
        }
        XCTAssertEqual(desk.problems, [])
    }

    func testAFailedSaveCanBeUndoneLater() throws {
        let desk = try Desk(), editor = desk.editor
        try desk.ledger.setArchived(true, desk.food.id)
        desk.step { editor.unarchive(desk.food.id) }
        editor.new = CategoryForm(name: "Fake Snacks", parent: desk.food.id)
        editor.addNew()
        let snacks = try XCTUnwrap(editor.selected), end = desk.ledger
        for round in 1...2 {
            desk.failsNextSave = true
            desk.undo.undo()
            RunLoop.main.run(until: .now + 0.05)
            XCTAssertTrue(desk.ledger == end)
            XCTAssertEqual(desk.problems.count, round * 2 - 1)
            desk.undo.undo()
            XCTAssertEqual(desk.ledger.categories[snacks]?.isArchived, true)
            let undone = desk.ledger
            desk.failsNextSave = true
            desk.undo.redo()
            RunLoop.main.run(until: .now + 0.05)
            XCTAssertTrue(desk.ledger == undone)
            XCTAssertEqual(desk.problems.count, round * 2)
            desk.undo.redo()
            XCTAssertTrue(desk.ledger == end)
        }
    }

    func testAddingInSettings() throws {
        let desk = try Desk(), editor = desk.editor
        editor.select(desk.groceries.id)
        editor.beginNew()
        XCTAssertEqual(editor.new?.parent, desk.food.id, "Starts beside the one that was open")
        editor.addNew()
        XCTAssertEqual(editor.new?.problem, "Give it a name.")
        editor.new?.name = "Fake Dining"
        editor.addNew()
        XCTAssertNil(editor.new)
        XCTAssertEqual(editor.name, "Fake Dining")
        XCTAssertEqual(desk.paths.prefix(3), ["Fake Food", "Fake Food › Fake Groceries", "Fake Food › Fake Dining"], "New ones go last")
        editor.new = CategoryForm(name: "Fake Extra", parent: desk.food.id)
        editor.new?.isIncome = true
        XCTAssertNil(editor.new?.parent)
        XCTAssertEqual(CategoryForm.places(isIncome: false, for: desk.food.id, in: desk.ledger).map(\.path), ["Fake Fun", "Fake Home"])
    }

    func testYourOwnColors() throws {
        let palette = try CategoryPalette(typed: " #2e86c9, abc,,#2E86C9\n000000 , ")
        XCTAssertEqual(palette.colors.map(\.rawValue), ["#2E86C9", "#AABBCC", "#000000"])
        XCTAssertEqual(palette.choices, palette.colors)
        XCTAssertEqual(CategoryPalette(rawValue: palette.rawValue), palette)
        XCTAssertEqual(try CategoryPalette(typed: " , ").choices, CategoryColor.standard)
        XCTAssertEqual(CategoryPalette().rawValue, "")
        for bad in ["#12345", "#GGGGGG", "+12345", "sky", "#2E86C9 #000000", "##000000"] {
            XCTAssertThrowsError(try CategoryPalette(typed: "#000000, " + bad), bad)
        }
        let many = (0..<500).map { String(format: "#%06X", $0) }.joined(separator: ",")
        XCTAssertEqual(try CategoryPalette(typed: many).colors.count, 500)

        let typing = CategoryPaletteTyping()
        typing.begin(palette)
        XCTAssertEqual(typing.text, "#2E86C9, #AABBCC, #000000")
        typing.type("nope")
        XCTAssertNil(typing.save())
        XCTAssertNotNil(typing.problem)
        XCTAssertEqual(typing.text, "nope", "Stays open to fix")
        typing.type("#fff")
        XCTAssertNil(typing.problem)
        XCTAssertEqual(typing.save()?.rawValue, "#FFFFFF")
        XCTAssertNil(typing.text)
    }

    func testKeys() throws {
        let desk = try Desk(), editor = desk.editor
        XCTAssertTrue(editor.listCommand(.down))
        XCTAssertEqual(editor.selected, desk.food.id)
        XCTAssertTrue(editor.listCommand(.down))
        XCTAssertEqual(editor.selected, desk.groceries.id)
        XCTAssertTrue(editor.listCommand(.up))
        XCTAssertTrue(editor.listCommand(.up))
        XCTAssertEqual(editor.selected, desk.food.id)
        XCTAssertNil(editor.nameRequest)
        XCTAssertTrue(editor.listCommand(.submit))
        XCTAssertNotNil(editor.nameRequest)
        XCTAssertFalse(editor.canMove(desk.food.id, by: -1))
        XCTAssertFalse(editor.canMove(desk.groceries.id, by: 1))
    }
}
