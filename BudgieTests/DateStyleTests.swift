import BudgieCore
import XCTest

final class DateStyleTests: XCTestCase {
    private func style(_ text: String) throws -> DateStyle { try DateStyle(typed: text) }

    func testShowingDates() throws {
        let day = CalendarDay("2001-02-03")!
        func check(_ pattern: String, shows text: String) throws {
            XCTAssertEqual(try style(pattern).text(day), text)
            XCTAssertGreaterThanOrEqual(try style(pattern).longest, text.count)
        }
        try check("mm/dd/yy", shows: "02/03/01")
        try check("dd mmm yyyy", shows: "03 Feb \(day.year)")
        try check("DD MMM YYYY", shows: "03 Feb \(day.year)")
        try check("d.m.yyyy", shows: "3.2.2001")
        try check("mmmm d, yyyy", shows: "February 3, \(day.year)")
        try check("yyyy-mm-dd", shows: "2001-02-03")
        XCTAssertEqual(DateStyle(), try style("yyyy-mm-dd"))
    }

    func testFormatsThatCannotWork() {
        for text in ["", "dd/mm", "dd/dd/yyyy", "mm/dd/y", "mmmmm d yyyy", "ddmmyyyy", "'mm/dd/yy'", "dd//mm/yy", "/dd/mm/yy", "dd/mm/yy/", "hh:mm",
                     "dd  mm yy", "dd of mmm yyyy", "dd      /      mm/yyyy"] {
            XCTAssertThrowsError(try style(text), text)
            XCTAssertNil(DateStyle(rawValue: text))
        }
    }

    /// Every date shown in a box must be read back as the same date, or saving a row would move it.
    func testEveryFormatReadsBackWhatItShows() throws {
        var days: [CalendarDay] = []
        // Every day of a leap year, and a few from years before and after it.
        for year in [1999, 2000, 2001, 2024] {
            for month in 1...12 { for day in year == 2000 ? Array(1...31) : [1, 13, 31] { if let date = CalendarDay(year: year, month: month, day: day) { days.append(date) } } }
        }
        let near = CalendarDay("2001-06-15")!
        let dayParts = ["d", "dd"], monthParts = ["m", "mm", "mmm", "mmmm"], yearParts = ["yy", "yyyy"]
        for d in dayParts { for m in monthParts { for y in yearParts { for mark in ["/", "-", ".", " ", ", "] {
            for order in [[d, m, y], [m, d, y], [y, m, d], [y, d, m], [d, y, m], [m, y, d]] {
                let style = try style(order.joined(separator: mark))
                for day in days {
                    let text = style.text(day)
                    guard style.date(typed: text, near: near) == day else { return XCTFail("\(style.rawValue) doesn't read back \(text)") }
                    XCTAssertLessThanOrEqual(text.count, style.longest)
                }
            }
        } } } }
    }

    func testTypingInTheChosenOrder() throws {
        let near = CalendarDay("2001-03-15")!
        func read(_ text: String, _ pattern: String) throws -> String? { try style(pattern).date(typed: text, near: near)?.text }
        let june = "2001-06-03", march = "2001-03-06"
        XCTAssertEqual(try read("3/6", "dd/mm/yy"), june)
        XCTAssertEqual(try read("3/6", "mm/dd/yy"), march)
        XCTAssertEqual(try read("3/6", "yyyy-mm-dd"), march)
        XCTAssertEqual(try read("3 6 \(near.year)", "dd mmm yyyy"), june)
        for pattern in ["dd/mm/yy", "mm/dd/yy", "dd mmm yyyy"] {
            XCTAssertEqual(try read("2001-03-06", pattern), march, "This form always works")
            XCTAssertEqual(try read("6 mar", pattern), march)
            XCTAssertEqual(try read("March 6, \(near.year)", pattern), march)
            XCTAssertEqual(try read("6", pattern), march)
            XCTAssertNil(try read("mar", pattern))
            XCTAssertNil(try read("ma 6", pattern))
            XCTAssertNil(try read("mar \(near.year)", pattern))
            XCTAssertNil(try read("31 jun", pattern))
        }
    }

    /// A short year is last when the format only has room for a full one.
    func testAShortYearWithAFullYearFormat() throws {
        let near = CalendarDay("2001-06-15")!, expected = "2001-03-15"
        let year = "0\(near.year % 100)"
        for pattern in ["yyyy-mm-dd", "yyyy mmm dd", "yyyy-dd-mm", "mmm yyyy dd", "dd mmm yyyy", "mm/dd/yyyy"] {
            for typed in ["15 mar \(year)", "Mar 15, \(year)", "15mar\(year)"] {
                XCTAssertEqual(try style(pattern).date(typed: typed, near: near)?.text, expected, "\(typed) in \(pattern)")
            }
        }
        for pattern in ["yyyy-mm-dd", "mmm yyyy dd", "mm/dd/yyyy"] {
            XCTAssertEqual(try style(pattern).date(typed: "3/15/\(year)", near: near)?.text, expected, pattern)
        }
        XCTAssertEqual(try style("yy-mm-dd").date(typed: "\(year)-03-15", near: near)?.text, expected, "This one does start with a short year")
    }
}
