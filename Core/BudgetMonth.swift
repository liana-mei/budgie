/// A month in the budget.
public struct BudgetMonth: Hashable, Comparable, Sendable {
    /// Counted from the year 0, so the next month is always one more.
    let number: Int

    public init(_ day: CalendarDay) { number = day.year * 12 + day.month - 1 }

    init(number: Int) { self.number = number }

    /// Stops at the first and last months there are.
    public func adding(_ months: Int) -> BudgetMonth { BudgetMonth(number: min(max(number + months, 12), 9999 * 12 + 11)) }

    /// Reads only the form 2001-01.
    public init?(_ text: String) {
        guard let first = CalendarDay(text + "-01") else { return nil }
        self.init(first)
    }

    public var firstDay: CalendarDay { CalendarDay(year: number / 12, month: number % 12 + 1, day: 1)! }

    /// The same form it reads.
    public var text: String { String(firstDay.text.prefix(7)) }

    public static func < (a: BudgetMonth, b: BudgetMonth) -> Bool { a.number < b.number }
}

/// Somewhere money can be assigned, in one month.
public struct BudgetSlot: Hashable, Sendable {
    public enum Target: Hashable, Sendable {
        case category(RecordID<BudgetCategory>)
        /// Money set aside for a card's bill.
        case card(RecordID<Account>)
    }

    public let target: Target
    public let month: BudgetMonth

    public init(_ target: Target, _ month: BudgetMonth) {
        self.target = target
        self.month = month
    }
}
