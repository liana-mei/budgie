import BudgieCore
import Foundation

/// One box in the row being typed.
enum EntryPlace: Hashable {
    enum Part: Hashable { case category, outflow, inflow, signed }

    case date, account, payee, category, transferCategory, memo, outflow, inflow, signed
    case part(UUID, Part)

    var name: String {
        switch self {
        case .date: "Date"
        case .account: "Account"
        case .payee: "Payee"
        case .category, .part(_, .category): "Category"
        case .transferCategory: "Category for this transfer"
        case .memo: "Memo"
        case .outflow, .part(_, .outflow): "Outflow"
        case .inflow, .part(_, .inflow): "Inflow"
        case .signed, .part(_, .signed): "Amount"
        }
    }
}

/// Why a row can't be saved yet, and where to fix it.
struct EntryProblem: Error, Equatable {
    let message: String
    let place: EntryPlace
}

/// A transaction as it is being typed, from one account's side. It may be incomplete.
struct TransactionDraft: Equatable, Redacted {
    /// What the category box can hold.
    enum Choice: Hashable {
        case category(RecordID<BudgetCategory>)
        case transfer(RecordID<Account>)
        case split
    }

    struct Amount: Equatable, Redacted {
        var outflow = ""
        var inflow = ""
        var signed = ""

        /// Nil when nothing is typed. Positive is money in.
        func value(_ columns: AmountColumns, _ place: (EntryPlace.Part) -> EntryPlace) throws(EntryProblem) -> Money? {
            func read(_ text: String, _ part: EntryPlace.Part) throws(EntryProblem) -> Money? {
                if text.allSatisfy(\.isWhitespace) { return nil }
                guard let money = Money(typed: text) else { throw EntryProblem(message: "That isn't an amount in dollars and cents.", place: place(part)) }
                return money
            }
            if columns == .signed { return try read(signed, .signed) }
            let out = try read(outflow, .outflow), into = try read(inflow, .inflow)
            if out != nil && into != nil { throw EntryProblem(message: "Use Outflow or Inflow, not both.", place: place(.inflow)) }
            for (money, part) in [(out, EntryPlace.Part.outflow), (into, .inflow)] {
                if let money, money < .zero { throw EntryProblem(message: "Leave out the minus sign, and use the other column instead.", place: place(part)) }
            }
            return out.map { -$0 } ?? into
        }

        init() {}

        init(_ money: Money) {
            signed = money.plain
            if money < .zero { outflow = (-money).plain } else { inflow = money.plain }
        }
    }

    /// One category's share of a split.
    struct Part: Identifiable, Equatable, Redacted {
        let id = UUID()
        var text = ""
        var category: RecordID<BudgetCategory>?
        var amount = Amount()
    }

    /// Nil for a new transaction.
    let original: LedgerTransaction?
    /// It came in without a category. The box shows nothing then, and leaving it empty is fine.
    private let wasUncategorized: Bool
    private let dates: DateStyle
    /// The date the row opened with. Left as it was, it is saved exactly, even if the format hides the century.
    private let openedOn: CalendarDay
    var date: String
    var account: RecordID<Account>?
    var accountText = ""
    var payee = ""
    var choice: Choice?
    var choiceText = ""
    var transferCategory: RecordID<BudgetCategory>?
    var transferText = ""
    var memo = ""
    var amount = Amount()
    var parts: [Part] = []

    init(date: CalendarDay, account: RecordID<Account>?, in ledger: Ledger, dates: DateStyle) {
        self.dates = dates
        original = nil
        wasUncategorized = false
        openedOn = date
        self.date = dates.text(date)
        self.account = account
        accountText = account.flatMap { ledger.accounts[$0]?.name } ?? ""
    }

    /// Nil for the rare kind a single row can't show, such as a transfer between three accounts.
    init?(_ transaction: LedgerTransaction, from account: RecordID<Account>, in ledger: Ledger, dates: DateStyle) {
        guard let own = transaction.lines.first(where: { $0.account == account }) else { return nil }
        original = transaction
        wasUncategorized = transaction.lines.contains { $0.category == BudgetCategory.uncategorized.id }
        self.dates = dates
        openedOn = transaction.date
        date = dates.text(transaction.date)
        self.account = account
        accountText = ledger.accounts[account]?.name ?? ""
        payee = transaction.payee
        memo = transaction.memo
        amount = Amount(own.amount)

        let others = transaction.lines.filter { $0.account != account }
        let transfers = others.compactMap(\.account)
        if transfers.isEmpty {
            if others.count == 1, let category = others[0].category {
                choice = wasUncategorized ? nil : .category(category)
            } else {
                choice = .split
                parts = others.map { line in
                    var part = Part()
                    part.category = line.category
                    part.text = line.category.map(ledger.label) ?? ""
                    part.amount = Amount(-line.amount)
                    return part
                }
            }
        } else {
            guard others.count == 1 else { return nil }
            choice = .transfer(transfers[0])
            transferCategory = transaction.lines.lazy.compactMap(\.category).first
            transferText = transferCategory.map(ledger.label) ?? ""
        }
        choiceText = choice.map { Self.name(of: $0, in: ledger) } ?? ""
    }

    static func name(of choice: Choice, in ledger: Ledger) -> String {
        switch choice {
        case .category(let id): ledger.label(of: id)
        case .transfer(let id): "\(RegisterRow.transferMark) \(ledger.accounts[id]?.name ?? "")"
        case .split: "Split"
        }
    }

    /// Money crossing the edge of the budget needs a category as well as the other account.
    func needsTransferCategory(in ledger: Ledger) -> Bool {
        guard case .transfer(let other) = choice, let account, let from = ledger.accounts[account], let to = ledger.accounts[other] else { return false }
        return from.isInBudget != to.isInBudget
    }

    /// The category chosen in a box. Nil while it is only half typed.
    func category(at place: EntryPlace) -> RecordID<BudgetCategory>? {
        switch place {
        case .category: if case .category(let id) = choice { id } else { nil }
        case .transferCategory: transferCategory
        case .part(let id, .category): parts.first { $0.id == id }?.category
        default: nil
        }
    }

    /// The boxes in the order Tab visits them.
    func places(_ columns: AmountColumns, showsAccount: Bool, skipsMemo: Bool = false, in ledger: Ledger) -> [EntryPlace] {
        var places: [EntryPlace] = [.date]
        if showsAccount { places.append(.account) }
        places += [.payee, .category]
        if needsTransferCategory(in: ledger) { places.append(.transferCategory) }
        if !skipsMemo { places.append(.memo) }
        places += columns == .signed ? [.signed] : [.outflow, .inflow]
        if choice == .split {
            for part in parts {
                places.append(.part(part.id, .category))
                places += columns == .signed ? [.part(part.id, .signed)] : [.part(part.id, .outflow), .part(part.id, .inflow)]
            }
        }
        return places
    }

    private func total(_ columns: AmountColumns) throws(EntryProblem) -> Money? {
        try amount.value(columns) { part in
            switch part {
            case .outflow: .outflow
            case .inflow: .inflow
            default: .signed
            }
        }
    }

    /// What is left to share out. Nil until the amounts make sense.
    func unassigned(_ columns: AmountColumns) -> Money? {
        guard choice == .split, let total = try? total(columns) else { return nil }
        var left = total
        for part in parts {
            guard let share = try? part.amount.value(columns, { .part(part.id, $0) }) ?? .zero else { return nil }
            left = left - share
        }
        return left
    }

    /// The finished transaction. The ledger still checks its own rules when it is added.
    func transaction(_ columns: AmountColumns, near day: CalendarDay, today: CalendarDay, enteredAt now: Date, in ledger: Ledger) throws(EntryProblem) -> LedgerTransaction {
        // An old row's two-digit year stays in its own century, and a new row's is near today.
        let typed = date == dates.text(openedOn) ? openedOn : dates.date(typed: date, near: day, century: original?.date ?? today)
        guard let date = typed else {
            throw EntryProblem(message: "That isn't a date. Try one like \(dates.text(day)).", place: .date)
        }
        guard let account else { throw EntryProblem(message: "Choose an account.", place: .account) }
        let isLeftEmpty = wasUncategorized && choiceText.allSatisfy(\.isWhitespace)
        guard let choice = choice ?? (isLeftEmpty ? .category(BudgetCategory.uncategorized.id) : nil) else { throw EntryProblem(message: "Choose a category.", place: .category) }
        guard let total = try total(columns) else {
            throw EntryProblem(message: "Enter an amount.", place: columns == .signed ? .signed : .outflow)
        }

        var lines: [Line] = [.account(account, total)]
        switch choice {
        case .category(let id):
            lines.append(.category(id, -total))
        case .transfer(let other):
            guard other != account else { throw EntryProblem(message: "Choose a different account to transfer to.", place: .category) }
            if needsTransferCategory(in: ledger) {
                guard let category = transferCategory else {
                    throw EntryProblem(message: "Money moving into or out of the budget needs a category.", place: .transferCategory)
                }
                // The category goes on the tracking side.
                if ledger.accounts[account]?.isInBudget == false {
                    lines = [.both(account, category, total), .account(other, -total)]
                } else {
                    lines.append(.both(other, category, -total))
                }
            } else {
                lines.append(.account(other, -total))
            }
        case .split:
            var left = total
            for part in parts {
                let share = try part.amount.value(columns) { .part(part.id, $0) }
                // An empty line at the end is only waiting to be typed in.
                if part.category == nil && share == nil && part.text.isEmpty { continue }
                guard let category = part.category else { throw EntryProblem(message: "Choose a category.", place: .part(part.id, .category)) }
                guard let share else {
                    throw EntryProblem(message: "Enter an amount.", place: .part(part.id, columns == .signed ? .signed : .outflow))
                }
                lines.append(.category(category, -share))
                left = left - share
            }
            guard lines.count > 1, left == .zero else {
                throw EntryProblem(message: "The split doesn't add up to the total yet.", place: parts.last.map { .part($0.id, .category) } ?? .category)
            }
        }
        do {
            return try LedgerTransaction(
                id: original?.id ?? .init(), date: date, payee: payee.trimmingCharacters(in: .whitespaces),
                memo: memo.trimmingCharacters(in: .whitespaces), lines: lines, enteredAt: original == nil ? now : original?.enteredAt)
        } catch { throw EntryProblem(message: error.message, place: .category) }
    }
}
