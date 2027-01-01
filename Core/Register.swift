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
    /// The other accounts and the categories, such as "Transfer: Savings" or "Groceries, Household".
    public let detail: String
    /// The same, with where each category is nested, such as "Food › Groceries".
    public let fullDetail: String
    /// One for each category that has a color, without repeats.
    public let colors: [CategoryColor]
    public let amount: Money
    /// What the account held after this. Nil when the list covers every account.
    public let balance: Money?
}

extension Ledger {
    /// Newest first. With no account, it lists every account's rows.
    public func register(for only: RecordID<Account>? = nil) -> [RegisterRow] {
        var rows: [RegisterRow] = []
        var balance = Money.zero
        let places = Dictionary(uniqueKeysWithValues: categoryTree().map { ($0.id, $0) })
        for transaction in activeTransactions() {
            var seen: [RecordID<Account>] = []
            for line in transaction.lines {
                if let account = line.account, !seen.contains(account) { seen.append(account) }
            }
            for account in seen where only == nil || only == account {
                let amount = transaction.lines.filter { $0.account == account }.map(\.amount).total()
                balance += amount
                let others = seen.filter { $0 != account }
                rows.append(RegisterRow(
                    id: .init(transaction: transaction.id, account: account),
                    date: transaction.date,
                    account: accounts[account]?.name ?? "",
                    payee: transaction.payee,
                    memo: transaction.memo,
                    detail: detail(of: transaction, besides: others) { categories[$0]?.name },
                    fullDetail: detail(of: transaction, besides: others) { places[$0]?.path ?? categories[$0]?.name },
                    colors: transaction.lines.reduce(into: []) { colors, line in
                        if let color = line.category.flatMap({ places[$0]?.color }), !colors.contains(color) { colors.append(color) }
                    },
                    amount: amount,
                    balance: only == nil ? nil : balance))
            }
        }
        return rows.reversed()
    }

    private func detail(of transaction: LedgerTransaction, besides others: [RecordID<Account>],
                        calling name: (RecordID<BudgetCategory>) -> String?) -> String {
        let names = others.compactMap { accounts[$0]?.name }
        var categoryNames: [String] = []
        for line in transaction.lines {
            if let name = line.category.flatMap(name), !categoryNames.contains(name) { categoryNames.append(name) }
        }
        let transfer = names.isEmpty ? [] : ["Transfer: " + names.joined(separator: ", ")]
        return (transfer + (categoryNames.isEmpty ? [] : [categoryNames.joined(separator: ", ")])).joined(separator: " · ")
    }
}
