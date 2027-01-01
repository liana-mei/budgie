/// A category in a register row, with the color to show it in.
public struct RegisterCategory: Identifiable, Hashable, Sendable, Redacted {
    public let id: RecordID<BudgetCategory>
    public let name: String
    public let color: CategoryColor?
}

/// One account's side of one transaction, so a transfer has a row in each account.
public struct RegisterRow: Identifiable, Hashable, Sendable, Redacted {
    public struct ID: Hashable, Sendable {
        public let transaction: RecordID<LedgerTransaction>
        public let account: RecordID<Account>

        public init(transaction: RecordID<LedgerTransaction>, account: RecordID<Account>) {
            self.transaction = transaction
            self.account = account
        }
    }

    public let id: ID
    public let date: CalendarDay
    public let account: String
    public let payee: String
    public let memo: String
    /// Goes before the other account's name.
    public static let transferMark = "⇄"
    /// The other accounts, such as "⇄ Savings". Empty when there are none.
    public let transfer: String
    public let categories: [RegisterCategory]
    /// The other accounts and the categories, such as "⇄ Savings" or "Groceries, Household".
    public let detail: String
    /// The same, with where each category is nested, such as "Food › Groceries".
    public let fullDetail: String
    public let amount: Money
    /// What the account held after this. Nil when the list covers every account, and for a pending row.
    public let balance: Money?
    /// The bank hasn't settled it, so it isn't in any balance yet.
    public let isPending: Bool
    /// It came from a bank's file. Otherwise it was typed in.
    public let isImported: Bool
    /// It was imported and is waiting for you to approve it.
    public let isToReview: Bool
    /// It was joined with another transaction, such as one you typed.
    public let isMatched: Bool

    /// One for each category that has a color, without repeats.
    public var colors: [CategoryColor] {
        categories.reduce(into: []) { if let color = $1.color, !$0.contains(color) { $0.append(color) } }
    }
}

extension Ledger {
    /// Newest first, after any that are pending. With no account, it lists every account's rows, and the ones to review
    /// come between the two. There, each transaction has one row, so a transfer isn't approved twice.
    public func register(for only: RecordID<Account>? = nil) -> [RegisterRow] {
        var rows: [RegisterRow] = []
        var balance = Money.zero
        let imported = Set(bankRows.values.lazy.filter { !$0.isUndone }.map(\.transaction))
        let waiting = toReview, matched = Set(bankRows.values.lazy.filter { !$0.isUndone && $0.joined != nil }.map(\.transaction))
        let places = Dictionary(uniqueKeysWithValues: categoryTree().map { ($0.id, $0) })
        let settled = activeTransactions(for: only)
        for (index, transaction) in (settled + upcomingTransactions(for: only)).enumerated() {
            let isPending = index >= settled.count
            var seen: [RecordID<Account>] = []
            for line in transaction.lines {
                if let account = line.account, !seen.contains(account) { seen.append(account) }
            }
            for account in seen where only == nil || only == account {
                let amount = transaction.lines.filter { $0.account == account }.map(\.amount).total()
                if !isPending { balance += amount }
                let others = seen.filter { $0 != account }
                rows.append(RegisterRow(
                    id: .init(transaction: transaction.id, account: account),
                    date: transaction.date,
                    account: accounts[account]?.name ?? "",
                    payee: transaction.payee,
                    memo: transaction.memo,
                    transfer: transfer(to: others),
                    categories: transaction.lines.reduce(into: []) { found, line in
                        guard let id = line.category, let category = categories[id], !found.contains(where: { $0.id == id }) else { return }
                        found.append(RegisterCategory(id: id, name: category.name, color: places[id]?.color))
                    },
                    detail: detail(of: transaction, besides: others) { categories[$0]?.name },
                    fullDetail: detail(of: transaction, besides: others) { places[$0]?.path ?? categories[$0]?.name },
                    amount: amount,
                    balance: only == nil || isPending ? nil : balance,
                    isPending: isPending,
                    isImported: imported.contains(transaction.id),
                    isToReview: !isPending && waiting.contains(transaction.id),
                    isMatched: matched.contains(transaction.id)))
            }
        }
        rows.reverse()
        guard only == nil, !waiting.isEmpty else { return rows }
        // The side the money left, if it is a transfer.
        let sides = Dictionary(rows.lazy.filter(\.isToReview).map { ($0.id.transaction, $0) }) { $0.amount <= $1.amount ? $0 : $1 }
        return rows.filter(\.isPending) + rows.filter { sides[$0.id.transaction]?.id == $0.id } + rows.filter { !$0.isPending && !$0.isToReview }
    }

    private func transfer(to others: [RecordID<Account>]) -> String {
        let names = others.compactMap { accounts[$0]?.name }
        return names.isEmpty ? "" : RegisterRow.transferMark + " " + names.joined(separator: ", ")
    }

    private func detail(of transaction: LedgerTransaction, besides others: [RecordID<Account>],
                        calling name: (RecordID<BudgetCategory>) -> String?) -> String {
        var categoryNames: [String] = []
        for line in transaction.lines {
            if let name = line.category.flatMap(name), !categoryNames.contains(name) { categoryNames.append(name) }
        }
        return [transfer(to: others), categoryNames.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
