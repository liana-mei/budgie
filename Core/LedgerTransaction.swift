import Foundation

/// One line of a transaction. A positive amount adds to an account or records spending.
/// A negative amount reduces an account or records income.
public enum Line: Hashable, Sendable, Redacted {
    case account(RecordID<Account>, Money)
    case category(RecordID<BudgetCategory>, Money)
    /// The tracking side of a transfer in or out of the budget. Net worth is unchanged, but the budget isn't.
    case both(RecordID<Account>, RecordID<BudgetCategory>, Money)

    public var amount: Money {
        switch self {
        case .account(_, let amount), .category(_, let amount), .both(_, _, let amount): amount
        }
    }

    public var account: RecordID<Account>? {
        switch self {
        case .account(let id, _), .both(let id, _, _): id
        case .category: nil
        }
    }

    public var category: RecordID<BudgetCategory>? {
        switch self {
        case .category(let id, _), .both(_, let id, _): id
        case .account: nil
        }
    }
}

/// A set of lines that sum to zero. An unbalanced one can't be made, whether new or edited.
public struct LedgerTransaction: Identifiable, Hashable, Sendable, Redacted {
    public let id: RecordID<LedgerTransaction>
    public var date: CalendarDay
    public var payee: String
    public var memo: String
    public private(set) var lines: [Line]
    /// The moment it was typed in, to the millisecond. It only puts transactions on the same day in order.
    /// Nil when nobody typed it in, such as a bank import.
    public let enteredAt: Date?
    /// Deleting only sets this mark, so it can be undone.
    public internal(set) var isDeleted: Bool

    public init(id: RecordID<LedgerTransaction> = .init(), date: CalendarDay, payee: String, memo: String = "",
                lines: [Line], enteredAt: Date? = nil, isDeleted: Bool = false) throws(LedgerError) {
        try Self.check(lines)
        self.id = id
        self.date = date
        self.payee = payee
        self.memo = memo
        self.lines = lines
        // Rounded, so it is the same after being saved and loaded.
        self.enteredAt = enteredAt.map { Date(timeIntervalSince1970: ($0.timeIntervalSince1970 * 1000).rounded() / 1000) }
        self.isDeleted = isDeleted
    }

    public mutating func setLines(_ new: [Line]) throws(LedgerError) {
        try Self.check(new)
        lines = new
    }

    private static func check(_ lines: [Line]) throws(LedgerError) {
        guard lines.count >= 2 else { throw .tooFewLines }
        // Checked before adding, so the sum can't overflow.
        guard lines.allSatisfy(\.amount.fitsInLine) else { throw .amountTooLarge }
        guard lines.map(\.amount).total() == .zero else { throw .unbalanced }
        let accounts = lines.compactMap(\.account)
        guard Set(accounts).count == accounts.count else { throw .repeatedAccount }
    }
}

/// One category's share of a purchase, refund or paycheck.
public struct Split: Hashable, Sendable, Redacted {
    public let category: RecordID<BudgetCategory>
    /// Positive is spending. Negative is income or a refund.
    public let amount: Money

    public init(_ category: RecordID<BudgetCategory>, _ amount: Money) {
        self.category = category
        self.amount = amount
    }
}

extension LedgerTransaction {
    /// A purchase, refund or income in one account. The account's line is worked out from the splits.
    public init(id: RecordID<LedgerTransaction> = .init(), date: CalendarDay, payee: String, memo: String = "",
                account: RecordID<Account>, splits: [Split], enteredAt: Date? = nil) throws(LedgerError) {
        guard splits.allSatisfy(\.amount.fitsInLine) else { throw .amountTooLarge }
        let total = splits.map(\.amount).total()
        try self.init(id: id, date: date, payee: payee, memo: memo,
                      lines: [.account(account, -total)] + splits.map { .category($0.category, $0.amount) },
                      enteredAt: enteredAt)
    }
}
