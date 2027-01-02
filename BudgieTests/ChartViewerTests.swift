import BudgieCore
import SwiftUI
import XCTest

@MainActor
final class ChartViewerTests: XCTestCase {
    private let food = BudgetCategory(name: "Fake Food", color: .moss), fun = BudgetCategory(name: "Fake Fun", position: 1)
    private let salary = BudgetCategory(name: "Fake Salary", isIncome: true)
    private let checking = Account(name: "Fake Checking", kind: .checking)
    private lazy var groceries = BudgetCategory(name: "Fake Groceries", parent: food.id)
    private lazy var dining = BudgetCategory(name: "Fake Dining", parent: food.id, position: 1)
    private var ledger = Ledger()
    private var listed: [ChartPart] = []
    private let february = BudgetMonth("2001-02")!, march = BudgetMonth("2001-03")!

    override func setUp() async throws {
        ledger = Ledger()
        listed = []
        try ledger.add(checking)
        for category in [food, fun, salary, groceries, dining] { try ledger.add(category) }
        try spend("2001-02-03", groceries, 3_000)
        try spend("2001-02-04", food, 500)
        try spend("2001-02-05", fun, 1_500)
        try spend("2001-03-01", dining, 2_000)
        try spend("2001-03-02", fun, -700)
        try spend("2001-03-03", salary, -9_000)
    }

    private func spend(_ date: String, _ category: BudgetCategory, _ cents: Int) throws {
        try ledger.add(LedgerTransaction(date: CalendarDay(date)!, payee: "Fake Shop", account: checking.id, splits: [Split(category.id, Money(cents: cents))]))
    }

    private func viewer() -> ChartViewer {
        let viewer = ChartViewer(ledger: { self.ledger }, today: { CalendarDay("2001-03-10")! }, list: { self.listed.append($0) })
        viewer.refresh()
        return viewer
    }

    func testBlocksStackFromZeroBothWays() throws {
        let sheet = viewer().sheet
        XCTAssertEqual(sheet.months.count, 12)
        XCTAssertEqual(sheet.series.map(\.name), ["Fake Food", "Fake Fun"])
        XCTAssertEqual(sheet.total, Money(cents: 6_300))
        XCTAssertEqual(sheet.blocks.map { [$0.from, $0.to] }, [[0, 35], [35, 50], [0, 20], [0, -7]])
        XCTAssertEqual(sheet.block(in: february, at: 40)?.id.series, .all(fun.id))
        XCTAssertEqual(sheet.block(in: march, at: -3)?.id.series, .all(fun.id))
        XCTAssertNil(sheet.block(in: march, at: 21))
    }

    func testTheScaleGoesBelowZeroOnlyWhenABlockDoes() throws {
        let viewer = viewer()
        // March has a refund larger than what was spent.
        XCTAssertEqual(viewer.sheet.ticks, [-20, 0, 20, 40, 60])
        viewer.inPercent = true
        XCTAssertEqual(viewer.sheet.ticks, [0, 25, 50, 75, 100])
        viewer.inPercent = false
        viewer.kind = .income
        XCTAssertEqual(viewer.sheet.ticks, [0, 25, 50, 75, 100])
        viewer.kind = .spending
        try spend("2001-03-04", fun, 700)
        viewer.refresh()
        XCTAssertEqual(viewer.sheet.ticks.first, 0)
        XCTAssertEqual(ChartSheet(Ledger(), .spending, months: [march]).ticks, [0])
    }

    func testNetPutsIncomeAboveZeroAndSpendingBelow() throws {
        let viewer = viewer()
        // Kept for the other charts, but this one is always in dollars.
        viewer.inPercent = true
        viewer.kind = .net
        XCTAssertEqual(viewer.sheet.series.map(\.name), ["Income", "Spending"])
        XCTAssertEqual(viewer.sheet.blocks.map { [$0.from, $0.to] }, [[0, -50], [0, 90], [0, -13]])
        XCTAssertEqual(viewer.sheet.totals.map(\.month), [february, march])
        XCTAssertEqual(viewer.sheet.totals.map(\.amount), [Money(cents: -5_000), Money(cents: 7_700)])
        XCTAssertEqual(viewer.sheet.total, Money(cents: 2_700))
        viewer.list(.income, in: march)
        viewer.list(.spending, in: march)
        XCTAssertEqual(listed.map(\.title), ["Income, March 2001", "Spending, March 2001"])
        XCTAssertEqual(listed.map { ledger.charted($0.scope, in: $0.categories, during: $0.months).count }, [1, 2])
        // The line stops at the last month with anything in it.
        viewer.span = .year
        XCTAssertEqual(viewer.sheet.months.count, 12)
        XCTAssertEqual(viewer.sheet.totals.count, 2)
    }

    func testPercentagesLeaveOutWhatIsBelowZero() {
        let viewer = viewer()
        viewer.inPercent = true
        XCTAssertEqual(viewer.sheet.blocks.map { [$0.from, $0.to] }, [[0, 70], [70, 100], [0, 100]])
        XCTAssertEqual(viewer.sheet.leftOut, [.init(series: .all(fun.id), month: march)])
    }

    func testOpeningACategoryShowsWhatIsInside() throws {
        let viewer = viewer()
        viewer.open(try XCTUnwrap(viewer.sheet[.all(fun.id)]))
        XCTAssertNil(viewer.opened)
        let outer = try XCTUnwrap(viewer.sheet[.all(food.id)])
        viewer.open(outer)
        XCTAssertEqual(viewer.path, "Fake Food")
        XCTAssertEqual(viewer.sheet.series.map(\.name), ["Fake Groceries", "Fake Dining", "Other"])
        XCTAssertEqual(viewer.sheet.total, outer.total)
        // They would all be the color of the one they are inside.
        XCTAssertEqual(Set(viewer.sheet.series.map(\.color)).count, 3)
        viewer.list(.own(food.id), in: february)
        XCTAssertEqual(listed.last?.title, "Fake Food, Other, February 2001")
        XCTAssertEqual(listed.last?.categories, [food.id])
        viewer.goUp()
        XCTAssertNil(viewer.opened)
        viewer.open(outer)
        viewer.kind = .income
        XCTAssertNil(viewer.opened)
        XCTAssertEqual(viewer.sheet.series.map(\.total), [Money(cents: 9_000)])
    }

    func testColorsStayWhenTheMonthsChange() throws {
        let other = BudgetCategory(name: "Fake Art", position: 0)
        try ledger.add(other)
        // Later than today, so only All Time shows it.
        try spend("2001-11-05", other, 100)
        let viewer = viewer(), before = viewer.sheet[.all(fun.id)]?.color
        XCTAssertNil(viewer.sheet[.all(other.id)])
        viewer.span = .all
        XCTAssertNotNil(viewer.sheet[.all(other.id)])
        XCTAssertEqual(viewer.sheet.months.last, BudgetMonth("2001-11"))
        XCTAssertEqual(viewer.sheet[.all(fun.id)]?.color, before)
        viewer.span = .year
        XCTAssertEqual(viewer.sheet.months.map(\.text).first, "2001-01")
        XCTAssertEqual(viewer.sheet.months.count, 12)
    }

    /// In full, for each choice.
    func testItDraws() throws {
        ledger = try FakeDataGenerator(seed: 1).year()
        let viewer = ChartViewer(ledger: { self.ledger }, today: { CalendarDay("2001-12-31")! }, list: { _ in })
        viewer.refresh()
        for change in [{}, { viewer.inPercent = true }, { viewer.kind = .income }, { viewer.kind = .net }] as [() -> Void] {
            change()
            let host = NSHostingView(rootView: ChartsScreen(viewer: viewer).environment(\.theme, ThemeChoice.allCases[0].theme()))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: .now + 0.3)
            let picture = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: picture)
            XCTAssertGreaterThan(picture.pixelsWide, 0)
        }
    }
}
