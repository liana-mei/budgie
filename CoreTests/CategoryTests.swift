import BudgieCore
import Foundation
import XCTest

final class CategoryTests: XCTestCase {
    private var ledger = Ledger()
    private let food = BudgetCategory(name: "Fake Food", color: .moss), groceries = BudgetCategory(name: "Fake Groceries")
    private let snacks = BudgetCategory(name: "Fake Snacks", color: .rose), home = BudgetCategory(name: "Fake Home")
    private let pay = BudgetCategory(name: "Fake Pay", isIncome: true)

    override func setUpWithError() throws {
        for category in [pay, home, food, groceries, snacks] { try ledger.add(category) }
        try ledger.move(groceries.id, under: food.id)
        try ledger.move(snacks.id, under: groceries.id)
    }

    private func refused(_ expected: LedgerError, line: UInt = #line, _ work: (inout Ledger) throws -> Void) {
        let before = ledger
        XCTAssertThrowsError(try work(&ledger), line: line) { XCTAssertEqual($0 as? LedgerError, expected, line: line) }
        XCTAssertTrue(ledger == before, "A refused change leaves nothing behind", line: line)
    }
    private var paths: [String] { ledger.categoryTree().map(\.path) }

    func testTheTree() {
        XCTAssertEqual(paths, ["Fake Food", "Fake Food › Fake Groceries", "Fake Food › Fake Groceries › Fake Snacks", "Fake Home", "Fake Pay"])
        XCTAssertEqual(ledger.categoryTree().map(\.depth), [0, 1, 2, 0, 0])
        XCTAssertEqual(ledger.categoryTree().map(\.color), [.moss, .moss, .rose, nil, nil], "The closest color above counts")
        XCTAssertEqual(ledger.descendants(of: food.id).map(\.id), [groceries.id, snacks.id])
    }

    func testNoColorStopsInheriting() throws {
        try ledger.setColor(.blank, groceries.id)
        try ledger.setColor(nil, snacks.id)
        XCTAssertEqual(ledger.categoryTree().prefix(3).map(\.color), [.moss, nil, nil], "What is inside one without a color has none to inherit")
        try ledger.setColor(nil, groceries.id)
        XCTAssertEqual(ledger.categoryTree().prefix(3).map(\.color), [.moss, .moss, .moss])
        try ledger.setColor(.blank, home.id)
        try ledger.move(home.id, under: food.id)
        XCTAssertEqual(ledger.categoryTree().first { $0.id == home.id }.map(\.color), .some(nil), "Chosen at the top, and kept inside a colored one")
        XCTAssertFalse(CategoryColor.standard.contains(.blank))
        XCTAssertNil(CategoryColor(hex: CategoryColor.blank.rawValue))
    }

    func testASharedNameShowsItsPlace() throws {
        let one = BudgetCategory(name: "Fake Other", parent: food.id), two = BudgetCategory(name: "fake other", parent: home.id)
        try ledger.add(one)
        XCTAssertEqual(ledger.label(of: one.id), "Fake Other")
        try ledger.add(two)
        XCTAssertEqual(ledger.label(of: one.id), "Fake Food › Fake Other")
        XCTAssertEqual(ledger.label(of: BudgetCategory.openingBalance.id), "Opening balance")
    }

    func testOrder() throws {
        let order = (1...4).map { BudgetCategory(name: "Fake \($0)") }
        ledger = Ledger()
        for category in order { try ledger.add(category) }
        XCTAssertEqual(paths, ["Fake 1", "Fake 2", "Fake 3", "Fake 4"], "By name until someone moves one")
        try ledger.move(order[3].id, under: nil, before: order[1].id)
        XCTAssertEqual(paths, ["Fake 1", "Fake 4", "Fake 2", "Fake 3"])
        try ledger.move(order[0].id, under: nil)
        XCTAssertEqual(paths, ["Fake 4", "Fake 2", "Fake 3", "Fake 1"])
    }

    func testPlacesThatCannotWork() throws {
        refused(.categoryInsideItself) { try $0.move(self.food.id, under: self.food.id) }
        refused(.categoryInsideItself) { try $0.move(self.food.id, under: self.snacks.id) }
        refused(.mixedCategoryKinds) { try $0.move(self.pay.id, under: self.food.id) }
        refused(.unknownCategory) { try $0.move(self.food.id, under: .init()) }
        refused(.unknownCategory) { try $0.add(BudgetCategory(name: "Fake Lost", parent: .init())) }
        refused(.builtInCategory) { try $0.move(self.food.id, under: BudgetCategory.openingBalance.id) }
        refused(.builtInCategory) { try $0.move(BudgetCategory.marketChange.id, under: nil) }
        refused(.builtInCategory) { try $0.setColor(.sky, BudgetCategory.marketChange.id) }
        try ledger.setArchived(true, home.id)
        refused(.archivedCategory) { try $0.move(self.food.id, under: self.home.id) }
        refused(.archivedCategory) { try $0.add(BudgetCategory(name: "Fake Late", parent: self.home.id)) }
    }

    func testArchivingTakesWhatIsInside() throws {
        func archived() -> Set<String> { Set(ledger.categories.values.filter(\.isArchived).map(\.name)) }
        try ledger.setArchived(true, food.id)
        XCTAssertEqual(archived(), ["Fake Food", "Fake Groceries", "Fake Snacks"])
        try ledger.setArchived(false, snacks.id)
        XCTAssertEqual(archived(), [], "It can't be in use inside an archived one")
        try ledger.setArchived(true, groceries.id)
        XCTAssertEqual(archived(), ["Fake Groceries", "Fake Snacks"])
    }

    func testPuttingCategoriesBack() throws {
        try ledger.setArchived(true, food.id)
        let old = [food, groceries, snacks].map { ledger.categories[$0.id]! }, before = paths
        try ledger.setArchived(false, food.id)
        try ledger.move(snacks.id, under: nil)
        let late = BudgetCategory(name: "Fake Late", parent: groceries.id)
        try ledger.add(late)
        XCTAssertEqual(try ledger.restore(old).map(\.id), [late.id])
        XCTAssertEqual(ledger.categories[late.id]?.isArchived, true, "One added since goes along, so undo is never refused")
        XCTAssertEqual(paths.filter { !$0.contains("Late") }, before)
        for category in old { XCTAssertTrue(ledger.categories[category.id] == category) }
    }

    func testRebuildingInAnyOrder() throws {
        for _ in 1...10 {
            XCTAssertTrue(try Ledger(accounts: [], categories: ledger.categories.values.filter { !$0.isBuiltIn }.shuffled(), transactions: []) == ledger)
        }
    }

    func testUse() throws {
        let card = Account(name: "Fake Card", kind: .creditCard)
        try ledger.add(card)
        func add(_ day: String, _ categories: [BudgetCategory]) throws -> LedgerTransaction {
            let new = try LedgerTransaction(date: CalendarDay(day)!, payee: "Fake Shop", account: card.id, splits: categories.map { Split($0.id, Money(cents: 1)) })
            try ledger.add(new)
            return new
        }
        func check(_ count: Int, _ earliest: String?, _ latest: String?, line: UInt = #line) {
            let use = ledger.use(of: food.id)
            XCTAssertEqual(use.transactions, count, line: line)
            XCTAssertEqual(use.earliest?.text, earliest, line: line)
            XCTAssertEqual(use.latest?.text, latest, line: line)
        }
        check(0, nil, nil)
        _ = try add("2001-02-10", [food, home])
        _ = try add("2001-01-15", [food, food])
        _ = try add("2001-03-01", [groceries])
        let late = try add("2001-04-01", [food])
        check(3, "2001-01-15", "2001-04-01")
        try ledger.setDeleted(true, late.id)
        check(2, "2001-01-15", "2001-02-10")
    }

    func testRegisterRowsKnowPlacesAndColors() throws {
        let card = Account(name: "Fake Card", kind: .creditCard)
        try ledger.add(card)
        try ledger.add(LedgerTransaction(date: CalendarDay("2001-01-15")!, payee: "Fake Shop", account: card.id, splits: [
            Split(groceries.id, Money(cents: 1)), Split(food.id, Money(cents: 2)), Split(home.id, Money(cents: 3)), Split(snacks.id, Money(cents: 4)),
        ]))
        let row = try XCTUnwrap(ledger.register().first)
        XCTAssertEqual(row.detail, "Fake Groceries, Fake Food, Fake Home, Fake Snacks")
        XCTAssertEqual(row.fullDetail, "Fake Food › Fake Groceries, Fake Food, Fake Home, Fake Food › Fake Groceries › Fake Snacks")
        XCTAssertEqual(row.colors, [.moss, .rose])
        XCTAssertEqual(row.categories.map(\.name), ["Fake Groceries", "Fake Food", "Fake Home", "Fake Snacks"])
        XCTAssertEqual(row.categories.map(\.color), [.moss, .moss, nil, .rose])
        XCTAssertEqual(row.transfer, "")
    }
}
