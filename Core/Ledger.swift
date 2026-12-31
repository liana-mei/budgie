import Foundation

/// Every account, category and transaction. All changes go through here, so the rules always hold.
/// Balances are worked out when asked for and never stored.
public struct Ledger: Equatable, Sendable, Redacted {
    public private(set) var accounts: [RecordID<Account>: Account] = [:]
    public private(set) var categories: [RecordID<BudgetCategory>: BudgetCategory]
    public private(set) var transactions: [RecordID<LedgerTransaction>: LedgerTransaction] = [:]

    public init() {
        categories = [BudgetCategory.openingBalance, .marketChange].reduce(into: [:]) { $0[$1.id] = $1 }
    }

    /// Rebuilds a saved ledger, checking every rule again. Built-in categories are added, not passed in.
    public init(accounts: [Account], categories: [BudgetCategory], transactions: [LedgerTransaction]) throws(LedgerError) {
        self.init()
        for account in accounts { try add(account) }
        for category in categories { try add(category) }
        for transaction in transactions {
            guard self.transactions[transaction.id] == nil else { throw .idAlreadyUsed }
            // Old transactions may use archived accounts and categories.
            try check(transaction, replacing: transaction)
            self.transactions[transaction.id] = transaction
        }
    }

    // MARK: Accounts and categories. They are archived, never deleted, so old transactions still point somewhere.

    public mutating func add(_ account: Account) throws(LedgerError) {
        guard accounts[account.id] == nil else { throw .idAlreadyUsed }
        accounts[account.id] = account
    }

    public mutating func add(_ category: BudgetCategory) throws(LedgerError) {
        guard categories[category.id] == nil else { throw .idAlreadyUsed }
        categories[category.id] = category
    }

    public mutating func rename(_ id: RecordID<Account>, to name: String) throws(LedgerError) {
        guard accounts[id] != nil else { throw .unknownAccount }
        accounts[id]?.name = name
    }

    public mutating func rename(_ id: RecordID<BudgetCategory>, to name: String) throws(LedgerError) {
        try requireOwn(id)
        categories[id]?.name = name
    }

    public mutating func setArchived(_ archived: Bool, _ id: RecordID<Account>) throws(LedgerError) {
        guard accounts[id] != nil else { throw .unknownAccount }
        accounts[id]?.isArchived = archived
    }

    public mutating func setArchived(_ archived: Bool, _ id: RecordID<BudgetCategory>) throws(LedgerError) {
        try requireOwn(id)
        categories[id]?.isArchived = archived
    }

    private func requireOwn(_ id: RecordID<BudgetCategory>) throws(LedgerError) {
        guard let category = categories[id] else { throw .unknownCategory }
        guard !category.isBuiltIn else { throw .builtInCategory }
    }

    // MARK: Transactions

    public mutating func add(_ transaction: LedgerTransaction) throws(LedgerError) {
        guard transactions[transaction.id] == nil else { throw .idAlreadyUsed }
        try check(transaction, replacing: nil)
        transactions[transaction.id] = transaction
    }

    public mutating func update(_ transaction: LedgerTransaction) throws(LedgerError) {
        guard let old = transactions[transaction.id] else { throw .unknownTransaction }
        try check(transaction, replacing: old)
        // Only setDeleted changes the mark, so saving an older copy can't quietly undo a deletion.
        var new = transaction
        new.isDeleted = old.isDeleted
        transactions[new.id] = new
    }

    public mutating func setDeleted(_ deleted: Bool, _ id: RecordID<LedgerTransaction>) throws(LedgerError) {
        guard transactions[id] != nil else { throw .unknownTransaction }
        transactions[id]?.isDeleted = deleted
    }

    /// The rules that depend on what kind of account or category each line names.
    private func check(_ new: LedgerTransaction, replacing old: LedgerTransaction?) throws(LedgerError) {
        // An old transaction may keep an archived account or category, but not gain one.
        let oldAccounts = Set(old?.lines.compactMap(\.account) ?? [])
        let oldCategories = Set(old?.lines.compactMap(\.category) ?? [])
        var accounts: [Account] = []
        var categories: [BudgetCategory] = []
        for line in new.lines {
            if let id = line.account {
                guard let account = self.accounts[id] else { throw .unknownAccount }
                guard !account.isArchived || oldAccounts.contains(id) else { throw .archivedAccount }
                accounts.append(account)
            }
            if let id = line.category {
                guard let category = self.categories[id] else { throw .unknownCategory }
                guard !category.isArchived || oldCategories.contains(id) else { throw .archivedCategory }
                categories.append(category)
            }
        }

        if new.lines.contains(where: { $0.account == nil }) {
            try checkPurchase(new, accounts, categories)
        } else {
            try checkTransfer(new, accounts, categories)
        }
    }

    /// Purchases, refunds, income, opening balances and market changes: one account, then categories.
    private func checkPurchase(_ new: LedgerTransaction, _ accounts: [Account], _ categories: [BudgetCategory]) throws(LedgerError) {
        guard accounts.count == 1 else { throw .oneAccountPerPurchase }
        for line in new.lines {
            if case .both = line { throw .categoryNotAllowed }
        }
        if categories.contains(where: \.isBuiltIn) {
            guard categories.count == 1 else { throw .builtInCategory }
            guard categories[0].kind != .marketChange || !accounts[0].isInBudget else { throw .notATrackingAccount }
        }
    }

    /// Moving money between accounts. It needs a category only when it crosses the edge of the budget,
    /// and the category goes on the tracking side.
    private func checkTransfer(_ new: LedgerTransaction, _ accounts: [Account], _ categories: [BudgetCategory]) throws(LedgerError) {
        guard !categories.contains(where: \.isBuiltIn) else { throw .builtInCategory }
        let crosses = Set(accounts.map(\.isInBudget)).count == 2
        for (line, account) in zip(new.lines, accounts) {
            let needed = crosses && !account.isInBudget
            if needed && line.category == nil { throw .categoryNeeded }
            if !needed && line.category != nil { throw .categoryNotAllowed }
        }
    }

    // MARK: Making entries that depend on the kind of account

    /// Moves money between two accounts. Give a category only when one of them is a tracking account
    /// and the other isn't.
    @discardableResult
    public mutating func transfer(
        id: RecordID<LedgerTransaction> = .init(), _ amount: Money, from: RecordID<Account>, to: RecordID<Account>,
        category: RecordID<BudgetCategory>? = nil, on date: CalendarDay, payee: String, memo: String = "",
        enteredAt: Date? = nil
    ) throws(LedgerError) -> LedgerTransaction {
        guard amount.fitsInLine else { throw .amountTooLarge }
        guard let source = accounts[from], let target = accounts[to] else { throw .unknownAccount }
        if category != nil && source.isInBudget == target.isInBudget { throw .categoryNotAllowed }

        func line(_ account: Account, _ amount: Money) -> Line {
            if let category, !account.isInBudget { .both(account.id, category, amount) } else { .account(account.id, amount) }
        }
        let new = try LedgerTransaction(id: id, date: date, payee: payee, memo: memo,
                                  lines: [line(source, -amount), line(target, amount)], enteredAt: enteredAt)
        try add(new)
        return new
    }

    /// Records what an account held when you started. Debts are negative.
    @discardableResult
    public mutating func setOpeningBalance(
        id: RecordID<LedgerTransaction> = .init(), of account: RecordID<Account>, to amount: Money, on date: CalendarDay,
        enteredAt: Date? = nil
    ) throws(LedgerError) -> LedgerTransaction {
        guard amount.fitsInLine else { throw .amountTooLarge }
        let new = try LedgerTransaction(id: id, date: date, payee: BudgetCategory.openingBalance.name, account: account,
                                  splits: [Split(BudgetCategory.openingBalance.id, -amount)], enteredAt: enteredAt)
        try add(new)
        return new
    }

    /// Records a tracking account's new balance by posting the difference to Market change.
    /// An unchanged balance is still recorded, because the net worth chart marks the dates you checked.
    @discardableResult
    public mutating func updateBalance(
        id: RecordID<LedgerTransaction> = .init(), of account: RecordID<Account>, to amount: Money, on date: CalendarDay,
        enteredAt: Date? = nil
    ) throws(LedgerError) -> LedgerTransaction {
        guard amount.fitsInLine else { throw .amountTooLarge }
        guard accounts[account] != nil else { throw .unknownAccount }
        let change = amount - balance(of: account, through: date)
        let new = try LedgerTransaction(id: id, date: date, payee: BudgetCategory.marketChange.name,
                                  lines: [.account(account, change), .category(BudgetCategory.marketChange.id, -change)],
                                  enteredAt: enteredAt)
        try add(new)
        return new
    }

    // MARK: Balances

    /// Transactions that count, oldest first. On the same day, ones with no entry time come first, then the
    /// order they were typed in. The ID breaks any tie left, so every device shows the same order.
    public func activeTransactions(through date: CalendarDay? = nil) -> [LedgerTransaction] {
        transactions.values
            .filter { counts($0, through: date) }
            .sorted {
                ($0.date, $0.enteredAt ?? .distantPast, $0.id.uuid.uuidString)
                    < ($1.date, $1.enteredAt ?? .distantPast, $1.id.uuid.uuidString)
            }
    }

    public func balance(of account: RecordID<Account>, through date: CalendarDay? = nil) -> Money {
        balances(through: date)[account] ?? .zero
    }

    /// Every account's balance, including accounts with no transactions.
    public func balances(through date: CalendarDay? = nil) -> [RecordID<Account>: Money] {
        var totals = accounts.mapValues { _ in Money.zero }
        for transaction in transactions.values where counts(transaction, through: date) {
            for line in transaction.lines {
                if let account = line.account { totals[account, default: .zero] += line.amount }
            }
        }
        return totals
    }

    public func netWorth(through date: CalendarDay? = nil) -> Money {
        balances(through: date).values.total()
    }

    private func counts(_ transaction: LedgerTransaction, through date: CalendarDay?) -> Bool {
        !transaction.isDeleted && date.map { transaction.date <= $0 } ?? true
    }
}
