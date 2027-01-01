import BudgieCore
import Foundation

/// The small form for adding an account, changing one, or recording a tracking account's new balance.
struct AccountForm: Identifiable, Equatable, Redacted {
    enum Purpose: Equatable {
        case add
        case edit(RecordID<Account>)
        case updateBalance(RecordID<Account>)
    }

    struct Problem: Error, Equatable {
        let message: String
    }

    let id = UUID()
    let purpose: Purpose
    private let dates: DateStyle
    var name = ""
    var kind = Account.Kind.checking
    var isArchived = false
    var amount = ""
    var date: String
    var problem: String?

    init(today: CalendarDay, dates: DateStyle) {
        purpose = .add
        self.dates = dates
        date = dates.text(today)
    }

    init(editing account: Account, today: CalendarDay, dates: DateStyle) {
        self.init(.edit(account.id), account, today, dates)
    }

    /// Nil for accounts in the budget, where a balance only changes through transactions.
    init?(updatingBalanceOf account: Account, today: CalendarDay, dates: DateStyle) {
        guard !account.isInBudget, !account.isArchived else { return nil }
        self.init(.updateBalance(account.id), account, today, dates)
    }

    private init(_ purpose: Purpose, _ account: Account, _ today: CalendarDay, _ dates: DateStyle) {
        self.purpose = purpose
        self.dates = dates
        name = account.name
        kind = account.kind
        isArchived = account.isArchived
        date = dates.text(today)
    }

    /// What someone owes is typed as a plain number and saved as a negative balance.
    var isOwed: Bool { kind.isOwed }

    /// Makes the change, or says what to fix. Returns how to undo and redo it, or nil if that isn't possible.
    func apply(to ledger: inout Ledger, today: CalendarDay, enteredAt now: Date) throws -> LedgerStep? {
        switch purpose {
        case .add:
            let account = Account(name: try checkedName(in: ledger, besides: nil), kind: kind)
            let (balance, day) = (try balance(isRequired: false), try day(near: today))
            try ledger.add(account)
            // Recorded even at zero, so its row is there to correct later.
            try ledger.setOpeningBalance(of: account.id, to: balance, on: day, enteredAt: now)
            // Accounts are never deleted, so there is nothing to undo.
            return nil
        case .edit(let id):
            guard let old = ledger.accounts[id] else { throw LedgerError.unknownAccount }
            // An old name is left alone, even if it wouldn't be allowed now.
            let newName = name == old.name ? name : try checkedName(in: ledger, besides: id)
            guard newName != old.name || isArchived != old.isArchived else { return nil }
            let archived = isArchived
            try ledger.rename(id, to: newName)
            try ledger.setArchived(archived, id)
            return LedgerStep(name: "Change Account") {
                try $0.rename(id, to: old.name)
                try $0.setArchived(old.isArchived, id)
            } redo: {
                try $0.rename(id, to: newName)
                try $0.setArchived(archived, id)
            }
        case .updateBalance(let id):
            let (balance, day) = (try balance(isRequired: true), try day(near: today))
            // The update only counts entries up to its own date, so a later balance would be thrown off.
            if let last = Self.lastKnownBalance(of: id, in: ledger), day < last {
                throw Problem(message: "This account already has a balance recorded for \(dates.text(last)). Use that date or a later one.")
            }
            let new = try ledger.updateBalance(of: id, to: balance, on: day, enteredAt: now)
            return LedgerStep(name: "Update Balance") { try $0.setDeleted(true, new.id) } redo: { try $0.setDeleted(false, new.id) }
        }
    }

    /// The date of the latest opening balance or balance update.
    private static func lastKnownBalance(of id: RecordID<Account>, in ledger: Ledger) -> CalendarDay? {
        ledger.activeTransactions().last { entry in
            entry.lines.contains { $0.account == id }
                && entry.lines.contains { $0.category == BudgetCategory.openingBalance.id || $0.category == BudgetCategory.marketChange.id }
        }?.date
    }

    private func checkedName(in ledger: Ledger, besides id: RecordID<Account>?) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Problem(message: "Give it a name.") }
        guard !ledger.accounts.values.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            throw Problem(message: "There's already an account with that name.")
        }
        return name
    }

    private func balance(isRequired: Bool) throws -> Money {
        if amount.allSatisfy(\.isWhitespace) {
            if isRequired { throw Problem(message: "Enter the balance.") }
            return .zero
        }
        guard let money = Money(typed: amount) else { throw Problem(message: "That isn't an amount in dollars and cents.") }
        guard isOwed else { return money }
        guard money >= .zero else {
            throw Problem(message: "Leave out the minus sign. If you're owed money instead, enter 0 and add the amount as an inflow.")
        }
        return -money
    }

    private func day(near today: CalendarDay) throws -> CalendarDay {
        guard let day = dates.date(typed: date, near: today) else { throw Problem(message: "That isn't a date. Try one like \(dates.text(today)).") }
        // Typing just a day and month in January means the December just gone, but would be read as the one ahead.
        guard day <= today else { throw Problem(message: "That date hasn't happened yet. Include the year if you meant an earlier one.") }
        return day
    }
}

/// How to take back a change to the ledger, and make it again.
struct LedgerStep {
    let name: String
    let undo: (inout Ledger) throws -> Void
    let redo: (inout Ledger) throws -> Void

    init(name: String, undo: @escaping (inout Ledger) throws -> Void, redo: @escaping (inout Ledger) throws -> Void) {
        self.name = name
        self.undo = undo
        self.redo = redo
    }
}

extension Account.Kind {
    var title: String {
        switch self {
        case .checking: "Checking"
        case .savings: "Savings"
        case .cash: "Cash"
        case .creditCard: "Credit Card"
        case .retirement: "Retirement"
        case .brokerage: "Brokerage"
        case .loan: "Loan"
        case .property: "Property"
        }
    }

    var isOwed: Bool { self == .creditCard || self == .loan }
}
