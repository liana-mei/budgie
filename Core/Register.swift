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
    public let amount: Money
    /// What the account held after this. Nil when the list covers every account.
    public let balance: Money?
}

extension Ledger {
    /// Newest first. With no account, it lists every account's rows.
    public func register(for only: RecordID<Account>? = nil) -> [RegisterRow] {
        var rows: [RegisterRow] = []
        var balance = Money.zero
        for transaction in activeTransactions() {
            var seen: [RecordID<Account>] = []
            for line in transaction.lines {
                if let account = line.account, !seen.contains(account) { seen.append(account) }
            }
            for account in seen where only == nil || only == account {
                let amount = transaction.lines.filter { $0.account == account }.map(\.amount).total()
                balance += amount
                rows.append(RegisterRow(
                    id: .init(transaction: transaction.id, account: account),
                    date: transaction.date,
                    account: accounts[account]?.name ?? "",
                    payee: transaction.payee,
                    memo: transaction.memo,
                    detail: detail(of: transaction, besides: seen.filter { $0 != account }),
                    amount: amount,
                    balance: only == nil ? nil : balance))
            }
        }
        return rows.reversed()
    }

    private func detail(of transaction: LedgerTransaction, besides others: [RecordID<Account>]) -> String {
        let names = others.compactMap { accounts[$0]?.name }
        var categoryNames: [String] = []
        for line in transaction.lines {
            if let name = line.category.flatMap({ categories[$0]?.name }), !categoryNames.contains(name) { categoryNames.append(name) }
        }
        let transfer = names.isEmpty ? [] : ["Transfer: " + names.joined(separator: ", ")]
        return (transfer + (categoryNames.isEmpty ? [] : [categoryNames.joined(separator: ", ")])).joined(separator: " · ")
    }
}
