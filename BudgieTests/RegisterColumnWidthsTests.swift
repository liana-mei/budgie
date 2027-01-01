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
}
