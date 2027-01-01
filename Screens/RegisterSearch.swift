import BudgieCore
import Foundation

/// A register's rows with the text to search in each. The text is put together once, not at every letter typed.
struct RegisterSearch: Redacted {
    private let rows: [(row: RegisterRow, text: String)]

    init(_ rows: [RegisterRow], dates: DateStyle = .init()) {
        self.rows = rows.map { ($0, $0.searchText(dates)) }
    }

    /// Every word must appear somewhere in the row. Amounts match with or without the dollar sign and commas.
    /// The row being edited stays, whatever it holds.
    func rows(matching search: String, keeping open: RegisterRow.ID? = nil) -> [RegisterRow] {
        let words = search.split(whereSeparator: \.isWhitespace).map(String.init)
        return rows.filter { row, text in
            row.id == open || words.allSatisfy { text.localizedStandardContains($0) }
        }.map(\.row)
    }
}

private extension RegisterRow {
    /// On separate lines, so a word can't match the end of one and the start of the next.
    func searchText(_ dates: DateStyle) -> String {
        [date.text, dates.text(date), account, payee, memo, fullDetail.spellingOutTransfers, transfer, amount.size, amount.size.filter { $0 != "," }, isPending ? "Pending" : "", isToReview ? "To review" : "", isMatched ? "Matched" : ""].joined(separator: "\n")
    }
}
