import XCTest

final class RegisterColumnWidthsTests: XCTestCase {
    private func total(_ widths: RegisterColumnWidths) -> CGFloat { widths.columns.map { widths[$0] }.reduce(0, +) }

    func testDraggingAnyEdgeKeepsTheWindowFull() {
        for showsAccount in [true, false] {
            for style in AmountColumns.allCases {
                let start = RegisterColumnWidths(width: 900, showsAccount: showsAccount, columns: style)
                for column in start.columns {
                    for distance: CGFloat in [-5_000, -30, 0, 30, 5_000] {
                        var changes = ColumnChanges()
                        changes[start.columns] = start.dragging(column, by: distance)
                        for width: CGFloat in [820, 900, 2_000] {
                            let normal = RegisterColumnWidths(width: width, showsAccount: showsAccount, columns: style)
                            let new = RegisterColumnWidths(width: width, showsAccount: showsAccount, columns: style, changes: changes)
                            XCTAssertEqual(total(new), total(normal), accuracy: 0.01)
                            for each in new.columns { XCTAssertGreaterThanOrEqual(new[each], each.minimum - 0.01) }
                        }
                    }
                }
            }
        }
    }

    func testDragAndReset() {
        let start = RegisterColumnWidths(width: 900, showsAccount: false, columns: .outAndIn)
        var changes = ColumnChanges()
        func now() -> RegisterColumnWidths { .init(width: 900, showsAccount: false, columns: .outAndIn, changes: changes) }
        changes[start.columns] = start.dragging(.payee, by: 25)
        XCTAssertEqual(now()[.payee], start[.payee] + 25, accuracy: 0.01)
        XCTAssertEqual(now()[.category], start[.category] - 25, accuracy: 0.01)
        XCTAssertEqual(now()[.date], start[.date])
        XCTAssertEqual(RegisterColumnWidths(width: 900, showsAccount: true, columns: .outAndIn, changes: changes),
                       RegisterColumnWidths(width: 900, showsAccount: true, columns: .outAndIn), "Other registers keep their own")
        changes[start.columns] = now().resetting(.payee)
        XCTAssertEqual(now(), start)
        XCTAssertEqual(changes, ColumnChanges(), "Nothing left to remember")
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
        XCTAssertEqual(total(widths), total(start), accuracy: 0.01)
        for column in widths.columns { XCTAssertLessThan(widths[column], 900) }
    }
}
