import BudgieCore

/// The sidebar's accounts, grouped and totalled.
struct AccountGroup: Identifiable {
    struct Row: Identifiable {
        let id: RecordID<Account>
        let name: String
        let balance: Money
    }

    let name: String
    let rows: [Row]

    var id: String { name }
    var total: Money { rows.map(\.balance).total() }

    /// Groups with no accounts are left out. Archived accounts come last, so the totals still add up to net worth.
    static func all(in ledger: Ledger) -> [AccountGroup] {
        let balances = ledger.balances()
        func group(_ name: String, _ belongs: (Account) -> Bool) -> AccountGroup {
            let accounts = ledger.accounts.values.filter(belongs)
                .sorted { ($0.name, $0.id.uuid.uuidString) < ($1.name, $1.id.uuid.uuidString) }
            return AccountGroup(name: name, rows: accounts.map { Row(id: $0.id, name: $0.name, balance: balances[$0.id] ?? .zero) })
        }
        return [
            group("Cash") { !$0.isArchived && $0.kind.group == .cash },
            group("Credit") { !$0.isArchived && $0.kind.group == .credit },
            group("Tracking") { !$0.isArchived && $0.kind.group == .tracking },
            group("Archived") { $0.isArchived },
        ].filter { !$0.rows.isEmpty }
    }
}
