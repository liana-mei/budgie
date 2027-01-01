import AppKit
import BudgieCore
import XCTest

final class RegisterColumnWidthsTests: XCTestCase {
    private func total(_ widths: RegisterColumnWidths) -> CGFloat { widths.total }

    func testDraggingChangesOneColumnAndNeverLeavesAGap() {
        for showsAccount in [true, false] {
            for style in AmountColumns.allCases {
                let start = RegisterColumnWidths(width: 900, showsAccount: showsAccount, columns: style)
                for column in start.columns {
                    for distance: CGFloat in [-5_000, -30, 0, 30, 400, 5_000] {
                        var changes = ColumnChanges()
                        changes[start.columns] = start.dragging(column, by: distance)
                        for width: CGFloat in [820, 900, 2_000] {
                            let normal = RegisterColumnWidths(width: width, showsAccount: showsAccount, columns: style)
                            let new = RegisterColumnWidths(width: width, showsAccount: showsAccount, columns: style, changes: changes)
                            XCTAssertGreaterThanOrEqual(total(new), total(normal) - 0.01)
                            for each in new.columns { XCTAssertGreaterThanOrEqual(new[each], new.minimum(each) - 0.01) }
                            guard width == 900, distance > 0 else { continue }
                            for each in new.columns where each != column { XCTAssertEqual(new[each], start[each], accuracy: 0.01) }
                            XCTAssertEqual(new[column], min(start[column] + distance, 2_000), accuracy: 0.01)
                        }
                    }
                }
            }
        }
    }

    func testDragAndReset() {
        let start = RegisterColumnWidths(width: 900, showsAccount: false, columns: .outAndIn)
        for distance: CGFloat in [300, 25, -25] {
            var changes = ColumnChanges()
            func now() -> RegisterColumnWidths { .init(width: 900, showsAccount: false, columns: .outAndIn, changes: changes) }
            changes[start.columns] = start.dragging(.payee, by: distance)
            XCTAssertEqual(now()[.payee], start[.payee] + distance, accuracy: 0.01)
            XCTAssertEqual(now()[.category], start[.category] + max(0, -distance), accuracy: 0.01, "Takes up the space, so there is no gap")
            XCTAssertEqual(total(now()), total(start) + max(0, distance), accuracy: 0.01)
            XCTAssertEqual(RegisterColumnWidths(width: 900, showsAccount: true, columns: .outAndIn, changes: changes),
                           RegisterColumnWidths(width: 900, showsAccount: true, columns: .outAndIn), "Other registers keep their own")
            changes[start.columns] = now().resetting(.payee)
            for column in start.columns { XCTAssertEqual(now()[column], start[column], accuracy: 0.01) }
            XCTAssertEqual(changes, ColumnChanges(), "Nothing left to remember")
        }
    }

    func testALongDateFormatGetsRoom() {
        let widths = RegisterColumnWidths(width: 900, showsAccount: false, columns: .outAndIn, dateWidth: 160)
        XCTAssertEqual(widths[.date], 160)
        XCTAssertEqual(total(widths), 900, accuracy: 0.01)
        XCTAssertEqual(widths.minimum(.date), 160)
    }

    func testAmountsFitBeforeWordsGetRoom() throws {
        let theme = Theme()
        for account in [Money(cents: 1_000), Money(cents: 12_345_678), Money(cents: -123_456_789)] {
            var ledger = Ledger()
            let checking = Account(name: "Fake Checking", kind: .checking), food = BudgetCategory(name: "Fake Food")
            try ledger.add(checking)
            try ledger.add(food)
            try ledger.setOpeningBalance(of: checking.id, to: account, on: CalendarDay("2001-01-01")!)
            try ledger.add(LedgerTransaction(date: CalendarDay("2001-01-02")!, payee: "Fake Shop", account: checking.id,
                                             splits: [Split(food.id, Money(cents: 250_000))]))
            let rows = ledger.register(for: checking.id), longest = LongestAmounts(rows).widths(theme)
            func fits(_ text: String, _ width: CGFloat) { XCTAssertLessThanOrEqual((text as NSString).size(withAttributes: [.font: theme.ledgerField]).width, width) }
            for style in AmountColumns.allCases {
                let widths = RegisterColumnWidths(width: 1_000, showsAccount: false, columns: style, dateWidth: theme.ledgerWidth(10), amountWidths: longest)
                for row in rows {
                    fits(try XCTUnwrap(row.balance).dollars, widths[.balance])
                    if style == .signed { fits(row.amount.dollars, widths[.signed]) } else {
                        fits(row.amount.size, widths[row.amount < .zero ? .outflow : .inflow])
                    }
                }
                XCTAssertEqual(total(widths), 1_000, accuracy: 0.01, "The balance is in view")
            }
        }
    }

    func testWordsGetNarrowBeforeTheBalanceLeavesTheWindow() {
        let money: [RegisterColumn: CGFloat] = [.outflow: 131, .inflow: 131, .balance: 146]
        let widths = RegisterColumnWidths(width: 884, showsAccount: false, columns: .outAndIn, dateWidth: 158, amountWidths: money)
        XCTAssertEqual(total(widths), 884, accuracy: 0.01)
        for (column, width) in money { XCTAssertEqual(widths[column], width) }
        for column in [RegisterColumn.payee, .category, .memo] { XCTAssertGreaterThanOrEqual(widths[column], 60) }
    }

    func testWidthsAreRemembered() throws {
        let start = RegisterColumnWidths(width: 900, showsAccount: false, columns: .signed)
        var changes = ColumnChanges()
        changes[start.columns] = start.dragging(.category, by: 40)
        XCTAssertEqual(try XCTUnwrap(ColumnChanges(rawValue: changes.rawValue)), changes)
        XCTAssertNil(ColumnChanges(rawValue: "not widths"))
        // Damaged numbers still give a usable register.
        let odd = try XCTUnwrap(ColumnChanges(rawValue: #"{"date-payee-category-memo-signed-balance":{"payee":-9e9,"memo":1e100,"date":9e3,"other":5}}"#))
        let widths = RegisterColumnWidths(width: 900, showsAccount: false, columns: .signed, changes: odd)
        XCTAssertGreaterThanOrEqual(total(widths), total(start) - 0.01)
        XCTAssertLessThan(total(widths), 20_000)
    }

    func testEveryChoiceOfColumnsFillsTheWindow() {
        for showsAccount in [true, false] {
            let choices = ColumnChoices.choices(showsAccount: showsAccount)
            for bits in 0..<(1 << choices.count) {
                let hidden = Set(choices.enumerated().filter { bits & (1 << $0.offset) != 0 }.map(\.element))
                for style in AmountColumns.allCases {
                    let widths = RegisterColumnWidths(width: 1_000, showsAccount: showsAccount, columns: style, hidden: hidden)
                    XCTAssertEqual(total(widths), 1_000, accuracy: 0.01)
                    XCTAssertEqual(widths.columns.first, .date)
                    for column in choices { XCTAssertEqual(widths.shows(column), !hidden.contains(column)) }
                }
            }
        }
    }

    func testColumnChoicesAreRememberedForEachKind() throws {
        var choices = ColumnChoices()
        XCTAssertEqual(choices[showsAccount: false], [.source], "Extra until you ask for it")
        choices[showsAccount: false] = [.memo]
        XCTAssertEqual(choices[showsAccount: true], [.source])
        XCTAssertEqual(try XCTUnwrap(ColumnChoices(rawValue: choices.rawValue)), choices)
        XCTAssertNil(ColumnChoices(rawValue: "not columns"))
        // The date and amounts can't be hidden, even by damage.
        XCTAssertEqual(try XCTUnwrap(ColumnChoices(rawValue: #"{"account":["date","outflow","memo","other"]}"#))[showsAccount: false], [.memo])
    }
}
