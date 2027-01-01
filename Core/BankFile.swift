import Foundation

/// A bank's file as a table of text. Nothing is interpreted here, so every cell stays as the bank wrote it.
public struct BankFile: Equatable, Sendable, Redacted {
    /// Why a file can't be used. The cases carry no details, so they are safe to show or log.
    public enum Problem: Error, Hashable, CaseIterable, Sendable {
        case tooLarge, notText, cutShort, noTransactions

        public var message: String {
            switch self {
            case .tooLarge: "This file is too large to be a list of transactions."
            case .notText: "This isn't a CSV file."
            case .cutShort: "This file looks cut short or damaged. Download it from your bank again."
            case .noTransactions: "No transactions were found in this file."
            }
        }
    }

    static let mostBytes = 20_000_000

    /// Empty if the file doesn't name its columns.
    public let headings: [String]
    /// Every row after the headings, except blank ones.
    public let rows: [[String]]
    public let columnCount: Int

    public init(_ data: Data) throws(Problem) {
        guard data.count <= Self.mostBytes else { throw .tooLarge }
        let text = try Self.text(data)
        // The right separator is the one that shows the most transactions.
        var best: (rows: [[String]], found: Int)?
        var isCutShort = false
        for separator in [",", ";", "\t"] as [Unicode.Scalar] {
            guard let rows = Self.table(text, separator) else {
                isCutShort = true
                continue
            }
            let found = rows.count(where: Self.isTransaction)
            if found > best?.found ?? 0 { best = (rows, found) }
        }
        guard let rows = best?.rows, let first = rows.firstIndex(where: Self.isTransaction) else {
            throw isCutShort ? .cutShort : .noTransactions
        }
        // The headings are the closest row above with no date or amount in it. Anything over them is about the account.
        // A row in between that does have one is a transaction that can't be read, and must not go unnoticed.
        let above = rows[..<first].lastIndex { row in !row.contains { BankDate.isDate($0) || Self.isAmount($0) } }
        let width = Self.width(rows[first])
        if let above, Self.width(rows[above]) > 1, rows[above].count + 1 >= width {
            headings = rows[above].map { $0.trimmingCharacters(in: .whitespaces) }
            self.rows = Array(rows[(above + 1)...])
        } else {
            headings = []
            self.rows = Array(rows[(above.map { $0 + 1 } ?? 0)...])
        }
        columnCount = max(headings.count, self.rows.map(Self.width).max() ?? 0)
    }

    /// What to call a column.
    public func title(_ column: Int) -> String {
        headings.indices.contains(column) && !headings[column].isEmpty ? headings[column] : "Column \(column + 1)"
    }

    /// One column's cells, without the empty ones.
    func cells(_ column: Int) -> [String] {
        rows.compactMap { $0.indices.contains(column) && !$0[column].allSatisfy(\.isWhitespace) ? $0[column] : nil }
    }

    /// Without the empty cells some banks leave at the end.
    private static func width(_ row: [String]) -> Int { (row.lastIndex { !$0.isEmpty } ?? -1) + 1 }

    private static func isTransaction(_ row: [String]) -> Bool {
        row.contains(where: BankDate.isDate) && row.contains { !BankDate.isDate($0) && Money(bank: $0) != nil }
    }

    static func isAmount(_ cell: String) -> Bool { cell.contains(".") && Money(bank: cell) != nil }

    // MARK: Reading text

    private static func text(_ data: Data) throws(Problem) -> String {
        let isUTF16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        guard var text = isUTF16 ? String(data: data, encoding: .utf16) : String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
        else { throw .notText }
        if text.unicodeScalars.first == "\u{FEFF}" { text.unicodeScalars.removeFirst() }
        // Spreadsheets and PDFs are full of these.
        let allowed: Set<Unicode.Scalar> = ["\n", "\r", "\t"]
        guard !text.unicodeScalars.contains(where: { $0.value < 32 && !allowed.contains($0) }), !text.hasPrefix("%PDF") else { throw .notText }
        return text
    }

    /// Nil if a quotation mark is never closed, because everything after it would be lost in one cell.
    private static func table(_ text: String, _ separator: Unicode.Scalar) -> [[String]]? {
        var rows: [[String]] = [], row: [String] = [], cell = String.UnicodeScalarView()
        var isQuoted = false, wasQuoted = false
        func isBlank() -> Bool { cell.allSatisfy { $0 == " " } }
        func endCell() {
            row.append(String(cell))
            cell = .init()
            wasQuoted = false
        }
        func endRow() {
            endCell()
            if row.contains(where: { !$0.allSatisfy(\.isWhitespace) }) { rows.append(row) }
            row = []
        }
        let scalars = text.unicodeScalars
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let next = scalars[index]
            index = scalars.index(after: index)
            if isQuoted {
                if next != "\"" {
                    cell.append(next)
                } else if index < scalars.endIndex, scalars[index] == "\"" {
                    // Two together stand for one.
                    cell.append(next)
                    index = scalars.index(after: index)
                } else {
                    isQuoted = false
                }
            } else if next == "\"", !wasQuoted, isBlank() {
                cell = .init()
                (isQuoted, wasQuoted) = (true, true)
            } else if next == separator {
                endCell()
            } else if next == "\n" || next == "\r" {
                endRow()
            } else {
                cell.append(next)
            }
        }
        endRow()
        return isQuoted ? nil : rows
    }
}

/// The order a bank writes its dates in.
public enum BankDate: String, CaseIterable, Codable, Sendable {
    case monthFirst, dayFirst, yearFirst

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    static func isDate(_ cell: String) -> Bool { allCases.contains { $0.day(cell) != nil } }

    /// Reads dates such as "01/31/2001", "2001-01-31", "20010131" and "31 Jan 2001". A time after one is ignored.
    /// Month names and four-digit years settle the order themselves.
    func day(_ cell: String) -> CalendarDay? {
        // Most cells aren't dates, and no date is longer than this.
        guard let first = cell.unicodeScalars.first(where: { $0 != " " }), cell.utf8.count <= 40, first.properties.isAlphabetic || first.properties.numericType != nil
        else { return nil }
        var words = cell.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) && $0 != ":" }.map(String.init)
        // Takes the time off "2001-01-31T10:20:00Z" and "1/31/2001 10:20 AM".
        if let time = words.firstIndex(where: { $0.contains(":") }) {
            let day = words[time].split(separator: "T")
            words = Array(words[..<time]) + (day.count == 2 ? [String(day[0])] : [])
        }
        if words.count == 1, words[0].count == 8, words[0].allSatisfy(\.isNumber) {
            let digits = Array(words[0])
            words = [String(digits[0..<4]), String(digits[4..<6]), String(digits[6..<8])]
        }
        guard words.count == 3 else { return nil }
        var namedMonth: Int?
        if let named = words.firstIndex(where: { $0.first?.isLetter == true }) {
            guard let number = Self.months.firstIndex(where: { words[named].lowercased().hasPrefix($0) }) else { return nil }
            namedMonth = number + 1
            words.remove(at: named)
        }
        let numbers = words.compactMap { $0.count <= 4 ? Int($0) : nil }
        guard numbers.count == words.count else { return nil }
        func year(_ index: Int) -> Int? {
            switch words[index].count {
            case 4: numbers[index]
            case 2: numbers[index] + (numbers[index] < 70 ? 2000 : 1900)
            default: nil
            }
        }
        if let month = namedMonth {
            let isYearFirst = words[0].count == 4
            return year(isYearFirst ? 0 : 1).flatMap { CalendarDay(year: $0, month: month, day: numbers[isYearFirst ? 1 : 0]) }
        }
        let isYearFirst = words[0].count == 4 || (self == .yearFirst && words[2].count != 4)
        if isYearFirst { return year(0).flatMap { CalendarDay(year: $0, month: numbers[1], day: numbers[2]) } }
        let (month, day) = self == .dayFirst ? (numbers[1], numbers[0]) : (numbers[0], numbers[1])
        return year(2).flatMap { CalendarDay(year: $0, month: month, day: day) }
    }
}
