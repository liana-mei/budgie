import Foundation

/// Every account, category and transaction. All changes go through here, so the rules always hold.
/// Balances are worked out when asked for and never stored.
public struct Ledger: Equatable, Sendable, Redacted {
    public private(set) var accounts: [RecordID<Account>: Account] = [:]
    public private(set) var categories: [RecordID<BudgetCategory>: BudgetCategory]
    public private(set) var transactions: [RecordID<LedgerTransaction>: LedgerTransaction] = [:]
    /// What banks' files said. Kept after an import is undone or a transaction is deleted.
    public private(set) var bankRows: [RecordID<BankRow>: BankRow] = [:]
    public private(set) var importedFiles: [RecordID<ImportedFile>: ImportedFile] = [:]
    /// How each account's bank lays out its files.
    public private(set) var bankLayouts: [RecordID<Account>: BankLayout] = [:]
    /// The secret behind the IDs of bank rows. It never changes once set, or old rows wouldn't be recognised.
    public private(set) var importKey: Data?
    /// The budget's first month. What happened before it is history. Nil until something is saved.
    public private(set) var budgetStart: BudgetMonth?
    /// The money given to each category and card each month. The rest of the budget is worked out from this.
    public private(set) var assigned: [BudgetSlot: Money] = [:]

    public init() {
        categories = [BudgetCategory.openingBalance, .marketChange, .uncategorized].reduce(into: [:]) { $0[$1.id] = $1 }
    }

    /// Rebuilds a saved ledger, checking every rule again. Built-in categories are added, not passed in.
    public init(accounts: [Account], categories: [BudgetCategory], transactions: [LedgerTransaction], bankRows: [BankRow] = [],
                importedFiles: [ImportedFile] = [], bankLayouts: [RecordID<Account>: BankLayout] = [:], importKey: Data? = nil,
                budgetStart: BudgetMonth? = nil, assigned: [BudgetSlot: Money] = [:]) throws(LedgerError) {
        self.init()
        for account in accounts { try add(account) }
        // All of them first, because one can be listed before the category it is inside.
        for category in categories {
            guard self.categories[category.id] == nil else { throw .idAlreadyUsed }
            self.categories[category.id] = category
        }
        try checkNesting()
        for transaction in transactions {
            guard self.transactions[transaction.id] == nil else { throw .idAlreadyUsed }
            // Old transactions may use archived accounts and categories.
            try check(transaction, replacing: transaction)
            self.transactions[transaction.id] = transaction
        }
        for file in importedFiles {
            guard self.importedFiles[file.id] == nil else { throw .idAlreadyUsed }
            self.importedFiles[file.id] = file
        }
        for row in bankRows {
            guard self.bankRows[row.id] == nil else { throw .idAlreadyUsed }
            guard self.accounts[row.account] != nil else { throw .unknownAccount }
            guard self.transactions[row.transaction] != nil else { throw .unknownTransaction }
            guard row.joined.map({ self.transactions[$0.from] != nil }) ?? true else { throw .unknownTransaction }
            guard row.file.map({ self.importedFiles[$0] != nil }) ?? true else { throw .unknownFile }
            self.bankRows[row.id] = row
        }
        guard bankLayouts.keys.allSatisfy({ self.accounts[$0] != nil }) else { throw .unknownAccount }
        self.bankLayouts = bankLayouts
        self.importKey = importKey
        guard budgetStart != nil || assigned.isEmpty else { throw .beforeBudget }
        for (slot, amount) in assigned { try check(slot.target, amount) }
        self.budgetStart = budgetStart
        self.assigned = assigned
    }

    // MARK: Accounts and categories. They are archived, never deleted, so old transactions still point somewhere.

    public mutating func add(_ account: Account) throws(LedgerError) {
        guard accounts[account.id] == nil else { throw .idAlreadyUsed }
        accounts[account.id] = account
    }

    public mutating func add(_ category: BudgetCategory) throws(LedgerError) {
        guard categories[category.id] == nil else { throw .idAlreadyUsed }
        try changeCategories { $0[category.id] = category }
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
        // Archiving takes everything inside along. Bringing one back also brings back what it is inside.
        var changed = [id] + descendants(of: id).map(\.id)
        var outer = archived ? nil : categories[id]?.parent
        while let next = outer {
            changed.append(next)
            outer = categories[next]?.parent
        }
        for id in changed { categories[id]?.isArchived = archived }
    }

    public mutating func setColor(_ color: CategoryColor?, _ id: RecordID<BudgetCategory>) throws(LedgerError) {
        try requireOwn(id)
        categories[id]?.color = color
    }

    /// Puts a category inside another, or at the top, just before one that is already there. Without one, it goes last.
    public mutating func move(_ id: RecordID<BudgetCategory>, under parent: RecordID<BudgetCategory>?,
                              before next: RecordID<BudgetCategory>? = nil) throws(LedgerError) {
        try requireOwn(id)
        var order = siblings(under: parent, isIncome: categories[id]?.kind == .income).map(\.id).filter { $0 != id }
        order.insert(id, at: next.flatMap { order.firstIndex(of: $0) } ?? order.count)
        try changeCategories {
            $0[id]?.parent = parent
            for (position, id) in order.enumerated() { $0[id]?.position = position }
        }
    }

    /// Puts categories back as they were, for undo. One added inside them since is archived if they are.
    /// Returns those extra ones as they were before, so undoing this can include them.
    public mutating func restore(_ old: [BudgetCategory]) throws(LedgerError) -> [BudgetCategory] {
        let before = categories
        for category in old { try requireOwn(category.id) }
        let added = Set(categories.keys).subtracting(old.map(\.id))
        try changeCategories { all in
            for category in old { all[category.id] = category }
            for category in old where category.isArchived {
                var waiting = [category.id]
                while let outer = waiting.popLast() {
                    for id in added where all[id]?.parent == outer && all[id]?.isArchived == false {
                        all[id]?.isArchived = true
                        waiting.append(id)
                    }
                }
            }
        }
        return added.compactMap { before[$0] == categories[$0] ? nil : before[$0] }
    }

    /// Nothing changes if the result would break a rule.
    private mutating func changeCategories(_ work: (inout [RecordID<BudgetCategory>: BudgetCategory]) -> Void) throws(LedgerError) {
        var new = self
        work(&new.categories)
        try new.checkNesting()
        self = new
    }

    private func checkNesting() throws(LedgerError) {
        for category in categories.values {
            guard let id = category.parent else { continue }
            guard let parent = categories[id] else { throw .unknownCategory }
            guard !parent.isBuiltIn && !category.isBuiltIn else { throw .builtInCategory }
            guard parent.kind == category.kind else { throw .mixedCategoryKinds }
            guard !parent.isArchived || category.isArchived else { throw .archivedCategory }
        }
        // Categories going around in a circle can't be reached from the top.
        guard categoryTree().count == categories.values.filter({ !$0.isBuiltIn }).count else { throw .categoryInsideItself }
    }

    private func requireOwn(_ id: RecordID<BudgetCategory>) throws(LedgerError) {
        guard let category = categories[id] else { throw .unknownCategory }
        guard !category.isBuiltIn else { throw .builtInCategory }
    }

    // MARK: Budget

    /// Sets how much a category or card gets in a month. Less than nothing takes back money carried into it.
    public mutating func assign(_ amount: Money, to slot: BudgetSlot) throws(LedgerError) {
        try check(slot.target, amount)
        guard let budgetStart, slot.month >= budgetStart else { throw .beforeBudget }
        guard amount != .zero || assigned[slot] != nil else { return }
        assigned[slot] = amount
    }

    /// Starts the budget, or starts it again. The cash held before this month becomes Ready to Assign, and everything in
    /// the month counts, even what was spent before today.
    /// Amounts are set to zero, not removed, so another device can't bring one back.
    public mutating func resetBudget(from month: BudgetMonth) {
        budgetStart = month
        assigned = assigned.mapValues { _ in .zero }
    }

    /// Puts an earlier budget back, for undo. Anything assigned since becomes zero.
    public mutating func restoreBudget(of old: Ledger) throws(LedgerError) {
        guard let start = old.budgetStart else { throw .beforeBudget }
        for (slot, amount) in old.assigned { try check(slot.target, amount) }
        budgetStart = start
        assigned = assigned.mapValues { _ in .zero }.merging(old.assigned) { $1 }
    }

    private func check(_ target: BudgetSlot.Target, _ amount: Money) throws(LedgerError) {
        guard amount.fitsInLine else { throw .amountTooLarge }
        switch target {
        case .category(let id):
            guard let category = categories[id] else { throw .unknownCategory }
            guard category.kind == .spending else { throw .cannotHoldMoney }
        case .card(let id):
            guard let account = accounts[id] else { throw .unknownAccount }
            guard account.kind.group == .credit else { throw .cannotHoldMoney }
        }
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

    /// Puts an earlier version back, for undo. It may use accounts and categories archived since.
    public mutating func restore(_ old: LedgerTransaction) throws(LedgerError) {
        guard let current = transactions[old.id] else { throw .unknownTransaction }
        try check(old, replacing: old)
        var new = old
        new.isDeleted = current.isDeleted
        transactions[new.id] = new
    }

    public mutating func setDeleted(_ deleted: Bool, _ id: RecordID<LedgerTransaction>) throws(LedgerError) {
        guard transactions[id] != nil else { throw .unknownTransaction }
        transactions[id]?.isDeleted = deleted
    }

    // MARK: Bank files

    /// Adds everything in an import, or nothing. `key` is the secret its IDs were made with.
    public mutating func add(_ new: BankImport, key: Data) throws(LedgerError) {
        guard importKey == nil || importKey == key else { throw .idAlreadyUsed }
        var ledger = self
        ledger.importKey = key
        try ledger.place(new)
        for (_, change) in new.joins { try ledger.apply(change) }
        self = ledger
    }

    /// Everything in an import except its matches, which are worked out from this.
    mutating func place(_ new: BankImport) throws(LedgerError) {
        var ledger = self
        ledger.bankLayouts[new.account] = new.layout
        ledger.importedFiles[new.source.id] = new.source
        for row in new.rows {
            guard bankRows[row.id]?.isUndone ?? true else { throw .idAlreadyUsed }
            ledger.bankRows[row.id] = row
        }
        for transaction in new.added {
            // One left from an import that was undone is replaced.
            guard transactions[transaction.id]?.isDeleted ?? true else { throw .idAlreadyUsed }
            try ledger.check(transaction, replacing: nil)
            ledger.transactions[transaction.id] = transaction
        }
        for (before, after) in new.settled {
            guard transactions[before.id] == before else { throw .unknownTransaction }
            try ledger.update(after)
        }
        self = ledger
    }

    /// Takes a whole import back. The layout is kept for the next try.
    public mutating func undo(_ old: BankImport) throws(LedgerError) {
        var ledger = self
        for (_, change) in old.joins.reversed() { try ledger.undo(change) }
        for row in old.rows { ledger.bankRows[row.id]?.isUndone = true }
        for transaction in old.added { try ledger.setDeleted(true, transaction.id) }
        for (before, _) in old.settled { try ledger.restore(before) }
        self = ledger
    }

    public mutating func apply(_ cleanup: PayeeCleanup) throws(LedgerError) {
        try replace(cleanup.transactions.map(\.after), cleanup.rows.map(\.after))
    }

    public mutating func undo(_ cleanup: PayeeCleanup) throws(LedgerError) {
        try replace(cleanup.transactions.map(\.before), cleanup.rows.map(\.before))
    }

    private mutating func replace(_ transactions: [LedgerTransaction], _ rows: [BankRow]) throws(LedgerError) {
        var ledger = self
        for transaction in transactions { try ledger.restore(transaction) }
        for row in rows { ledger.bankRows[row.id] = row }
        self = ledger
    }

    /// Refused if something it changes is no longer as it was.
    public mutating func apply(_ change: ReviewChange) throws(LedgerError) {
        guard change.transactions.allSatisfy({ transactions[$0.before.id] == $0.before }), change.rows.allSatisfy({ bankRows[$0.before.id] == $0.before })
        else { throw .unknownTransaction }
        try put(change.transactions.map(\.after), change.rows.map(\.after))
    }

    public mutating func undo(_ change: ReviewChange) throws(LedgerError) {
        try put(change.transactions.map(\.before), change.rows.map(\.before))
    }

    /// Exactly as given, deleted or not.
    private mutating func put(_ transactions: [LedgerTransaction], _ rows: [BankRow]) throws(LedgerError) {
        for transaction in transactions { try check(transaction, replacing: transaction) }
        for transaction in transactions { self.transactions[transaction.id] = transaction }
        for row in rows { bankRows[row.id] = row }
    }

    /// Transactions the bank hasn't settled yet. They show as upcoming and count toward nothing.
    public var pendingTransactions: Set<RecordID<LedgerTransaction>> {
        let pending = Set(bankRows.values.lazy.filter { $0.isPending && !$0.isUndone }.map(\.transaction))
        return pending.isEmpty ? [] : pending.subtracting(bankRows.values.lazy.filter { !$0.isPending && !$0.isUndone }.map(\.transaction))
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
    /// With an account, only the ones that touch it.
    public func activeTransactions(through date: CalendarDay? = nil, for account: RecordID<Account>? = nil) -> [LedgerTransaction] {
        let pending = pendingTransactions
        return sorted(transactions.values.filter { !pending.contains($0.id) }, through: date, for: account)
    }

    /// Pending ones, in the same order.
    func upcomingTransactions(for account: RecordID<Account>?) -> [LedgerTransaction] {
        sorted(pendingTransactions.compactMap { transactions[$0] }, through: nil, for: account)
    }

    private func sorted(_ entries: [LedgerTransaction], through date: CalendarDay?, for account: RecordID<Account>?) -> [LedgerTransaction] {
        entries
            .filter { entry in counts(entry, through: date) && (account == nil || entry.lines.contains { $0.account == account }) }
            .sorted { a, b in
                if a.date != b.date { return a.date < b.date }
                let (first, second) = (a.enteredAt ?? .distantPast, b.enteredAt ?? .distantPast)
                if first != second { return first < second }
                // Writing out an ID is slow, so it happens only for a tie.
                return a.id.uuid.uuidString < b.id.uuid.uuidString
            }
    }

    public func balance(of account: RecordID<Account>, through date: CalendarDay? = nil) -> Money {
        balances(through: date)[account] ?? .zero
    }

    /// Every account's balance, including accounts with no transactions.
    public func balances(through date: CalendarDay? = nil) -> [RecordID<Account>: Money] {
        var totals = accounts.mapValues { _ in Money.zero }
        let pending = pendingTransactions
        for transaction in transactions.values where counts(transaction, through: date) && !pending.contains(transaction.id) {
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
