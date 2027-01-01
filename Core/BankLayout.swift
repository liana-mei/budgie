import Foundation

/// Which column of a bank's file holds what. Saved for each account, so it is only set up once.
public struct BankLayout: Codable, Hashable, Sendable {
    /// From the file this was made for, to recognise the next one.
    public let headings: [String]
    public let columnCount: Int

    public var date: Int
    public var dateOrder: BankDate
    public var payee: Int?
    /// Money out and money in have a column each.
    public var hasTwoAmounts: Bool
    /// The only amount, or the money out.
    public var amount: Int
    /// The money in. Used only with two amounts.
    public var inflow: Int
    /// The bank shows spending as a plus.
    public var isFlipped: Bool
    /// Says which transactions are pending.
    public var status: Int?

    public func fits(_ file: BankFile) -> Bool { headings == file.headings && columnCount == file.columnCount }
}

extension BankLayout {
    /// The best guess for a file from this kind of account. The person can correct it.
    public init(guessing file: BankFile, for kind: Account.Kind?) {
        let columns = Array(0..<file.columnCount)
        let names = columns.map { file.title($0).lowercased() }
        let cells = columns.map(file.cells)
        /// The first column with one of these words in its heading, trying the words in order.
        func named(_ words: [String], where fits: (Int) -> Bool) -> Int? {
            let columns = columns.filter(fits)
            for word in words {
                if let found = columns.first(where: { names[$0] == word }) ?? columns.first(where: { names[$0].contains(word) }) { return found }
            }
            return nil
        }
        func mostly(_ column: Int, _ test: (String) -> Bool) -> Bool {
            !cells[column].isEmpty && cells[column].count(where: test) * 5 >= cells[column].count * 4
        }

        // When it happened comes before when the bank finished with it.
        let dates = columns.filter { mostly($0, BankDate.isDate) }
        let date = named(["transaction date", "trans. date", "trans date", "date"], where: dates.contains) ?? dates.first
            ?? columns.max { cells[$0].count(where: BankDate.isDate) < cells[$1].count(where: BankDate.isDate) } ?? 0

        let money = columns.filter { column in column != date && !dates.contains(column) && !names[column].contains("balance") && mostly(column) { Money(bank: $0) != nil } }
        // Either can be empty, such as the money in when a month had no refunds.
        func mayHoldMoney(_ column: Int) -> Bool { cells[column].isEmpty || cells[column].contains { Money(bank: $0) != nil } }
        let out = named(["debit", "withdrawal", "money out", "paid out", "outflow"], where: mayHoldMoney)
        let into = named(["credit", "deposit", "money in", "paid in", "inflow"], where: { mayHoldMoney($0) && $0 != out })
        let single = named(["amount"], where: { money.contains($0) && $0 != out && $0 != into })
            ?? money.first { mostly($0, BankFile.isAmount) } ?? money.first
            ?? columns.first { $0 != date && cells[$0].contains { Money(bank: $0) != nil } } ?? 0
        let hasTwoAmounts = out != nil && into != nil

        let statuses: Set = ["pending", "posted", "cleared"]
        let status = columns.first { mostly($0) { statuses.contains($0.trimmingCharacters(in: .whitespaces).lowercased()) } }

        let words = columns.filter { $0 != date && $0 != status && !dates.contains($0) && !mostly($0) { Money(bank: $0) != nil } && !cells[$0].isEmpty }
        func letters(_ column: Int) -> Int { cells[column].reduce(0) { $0 + $1.count(where: \.isLetter) } }
        let payee = named(["payee", "merchant", "description", "name", "details", "memo"], where: words.contains) ?? words.max { letters($0) < letters($1) }

        // People buy with a card far more often than they pay it off, so mostly pluses means a plus is spending.
        let amounts = cells[single].compactMap { Money(bank: $0) }
        let isFlipped = !hasTwoAmounts && kind?.group == .credit && amounts.count { $0 > .zero } > amounts.count { $0 < .zero }

        self.init(headings: file.headings, columnCount: file.columnCount, date: date, dateOrder: Self.orders(file, date: date).first ?? .monthFirst,
                  payee: payee, hasTwoAmounts: hasTwoAmounts, amount: hasTwoAmounts ? out ?? single : single,
                  inflow: into ?? single, isFlipped: isFlipped, status: status)
    }

    /// The orders that read every date in the column. More than one means the file alone can't settle it.
    public static func orders(_ file: BankFile, date: Int) -> [BankDate] {
        let cells = file.cells(date).filter(BankDate.isDate)
        let orders = BankDate.allCases.filter { order in cells.allSatisfy { order.day($0) != nil } }
        // Different orders that read the same dates are no choice at all.
        var found: [[CalendarDay?]] = []
        return orders.filter { order in
            let days = cells.map(order.day)
            defer { found.append(days) }
            return !found.contains(days)
        }
    }

    /// What a row says, or nil if it has no date or no clear amount.
    func read(_ row: [String]) -> (date: CalendarDay, payee: String, amount: Money, isPending: Bool)? {
        func cell(_ column: Int?) -> String {
            guard let column, row.indices.contains(column) else { return "" }
            return row[column].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        guard let date = dateOrder.day(cell(date)), let amount = amount(cell(amount), cell(inflow)) else { return nil }
        return (date, cell(payee), isFlipped ? -amount : amount, cell(status).lowercased().contains("pending"))
    }

    private func amount(_ first: String, _ second: String) -> Money? {
        guard hasTwoAmounts else { return Money(bank: first) }
        let (out, into) = (Money(bank: first), Money(bank: second))
        // Text that isn't an amount must not pass as an empty cell.
        guard out != nil || first.isEmpty, into != nil || second.isEmpty else { return nil }
        // Banks fill the other column with nothing or zero. Some also write money out with a minus.
        switch (out ?? .zero, into ?? .zero) {
        case (.zero, .zero): return out ?? into
        case (let out, .zero): return out < .zero ? out : -out
        case (.zero, let into): return into
        default: return nil
        }
    }
}
