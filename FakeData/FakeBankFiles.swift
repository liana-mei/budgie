import BudgieCore

/// Made-up files like the ones banks offer. Each later file overlaps the one before it.
enum FakeBankFiles {
    private typealias Row = (date: String, payee: String, cents: Int, isPending: Bool)

    /// Only Budgie Dev moves them out of 2001, while it runs. The month must have 31 days.
    static func all(in month: BudgetMonth = BudgetMonth("2001-12")!) -> [(name: String, text: String)] {
        func moved(_ rows: some Sequence<Row>) -> [Row] {
            rows.map { ($0.date.replacing("2001-12", with: month.text), $0.payee, $0.cents, $0.isPending) }
        }
        return [
            ("Fake Checking 1.csv", checking(moved(checkingRows.prefix(6)))),
            ("Fake Checking 2.csv", checking(moved(checkingRows.suffix(6)))),
            ("Fake Card 1.csv", card(moved(cardRows + cardPending))),
            ("Fake Card 2.csv", card(moved(cardRows + cardSettled))),
            ("Fake Checking 3.csv", checking(moved(checkingRows.suffix(2) + checkingPayment))),
            ("Fake Card 3.csv", card(moved(cardPayment + cardTip))),
        ]
    }

    /// The last whole month with 31 days.
    static func recent(_ today: CalendarDay) -> BudgetMonth {
        (1...3).lazy.map { BudgetMonth(today).adding(-$0) }.first { CalendarDay(year: $0.firstDay.year, month: $0.firstDay.month, day: 31) != nil }!
    }

    private static let checkingRows: [Row] = [
        ("2001-12-10", "Fake Grocer 0423", -6_215, false),
        ("2001-12-12", "Fake Diner, Downtown", -2_480, false),
        ("2001-12-14", "FAKE EMPLOYER PAYROLL", 240_000, false),
        ("2001-12-17", "Fake Water Company", -5_130, false),
        ("2001-12-19", "Fake Parking", -700, false),
        ("2001-12-19", "Fake Parking", -700, false),
        ("2001-12-22", "Fake Gift Shop", -3_599, false),
        ("2001-12-27", "Fake Grocer 0423", -8_804, false),
    ]

    /// Two identical coffees on one day, which are both real.
    private static let cardRows: [Row] = [
        ("2001-12-20", "SQ *Fake Cup 0423", -500, false),
        ("2001-12-20", "SQ *Fake Cup 0423", -500, false),
        ("2001-12-21", "Fake Outfitter Refund", 2_750, false),
        ("2001-12-26", "Fake Cinema", -1_850, false),
    ]
    private static let cardPending: [Row] = [
        ("2001-12-28", "Fake Hotel", -14_200, true),
        ("2001-12-29", "Fake Noodle Bar", -2_300, true),
    ]
    /// The hotel has its final date and a longer name. The noodle bar is still pending.
    private static let cardSettled: [Row] = [
        ("2001-12-29", "Fake Noodle Bar", -2_300, true),
        ("2001-12-30", "Fake Hotel Springfield", -14_200, false),
        ("2001-12-31", "Fake Transit", -275, false),
    ]

    /// The two sides of one payment, and the noodle bar with a tip added.
    private static let checkingPayment: [Row] = [("2001-12-28", "FAKE CARD AUTOPAY", -15_000, false)]
    private static let cardPayment: [Row] = [("2001-12-30", "Fake Payment Thank You", 15_000, false)]
    private static let cardTip: [Row] = [("2001-12-31", "Fake Noodle Bar", -2_800, false)]

    /// One amount column, with spending as a minus.
    private static func checking(_ rows: some Sequence<Row>) -> String {
        table(["Date", "Description", "Amount"], rows.map { [slashes($0.date), $0.payee, Money(cents: $0.cents).plain] })
    }

    /// Money out and money in apart, and a column that says what is pending.
    private static func card(_ rows: some Sequence<Row>) -> String {
        table(["Status", "Transaction Date", "Description", "Debit", "Credit"], rows.map { row in
            let size = Money(cents: abs(row.cents)).plain
            return [row.isPending ? "Pending" : "Posted", row.date, row.payee, row.cents < 0 ? size : "", row.cents < 0 ? "" : size]
        })
    }

    private static func slashes(_ date: String) -> String {
        let parts = date.split(separator: "-")
        return "\(parts[1])/\(parts[2])/\(parts[0])"
    }

    private static func table(_ headings: [String], _ rows: [[String]]) -> String {
        ([headings] + rows).map { $0.map { $0.contains(",") ? "\"\($0)\"" : $0 }.joined(separator: ",") + "\r\n" }.joined()
    }
}
