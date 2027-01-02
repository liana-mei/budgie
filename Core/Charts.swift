/// What a chart adds up.
public enum ChartScope: Hashable, Sendable {
    /// What was spent, less refunds, whichever kind of account paid.
    case spending
    /// The same, with money moved between the budget and tracking accounts, such as investing and paying off a loan.
    case spendingAndMoves
    case income
}

extension Ledger {
    /// Each category's total in every month it was used, over the whole ledger. Income is positive here.
    public func chartTotals(_ scope: ChartScope) -> [BudgetMonth: [RecordID<BudgetCategory>: Money]] {
        var months: [BudgetMonth: [RecordID<BudgetCategory>: Money]] = [:]
        let pending = pendingTransactions
        for entry in transactions.values where !entry.isDeleted && !pending.contains(entry.id) {
            for line in entry.lines {
                guard let id = charted(line, scope) else { continue }
                months[BudgetMonth(entry.date), default: [:]][id, default: .zero] += scope == .income ? -line.amount : line.amount
            }
        }
        return months
    }

    /// The transactions behind part of a chart.
    public func charted(_ scope: ChartScope, in categories: Set<RecordID<BudgetCategory>>,
                        during months: ClosedRange<BudgetMonth>) -> Set<RecordID<LedgerTransaction>> {
        let pending = pendingTransactions
        return Set(transactions.values.lazy.filter { entry in
            !entry.isDeleted && !pending.contains(entry.id) && months.contains(BudgetMonth(entry.date))
                && entry.lines.contains { line in charted(line, scope).map(categories.contains) ?? false }
        }.map(\.id))
    }

    /// The category a line counts under, or nil if this chart leaves it out. Opening balances and market change never count.
    private func charted(_ line: Line, _ scope: ChartScope) -> RecordID<BudgetCategory>? {
        guard let id = line.category, let kind = categories[id]?.kind else { return nil }
        // Net worth is unchanged when a line also names an account, so nothing was spent or earned.
        let isMove = line.account != nil
        return switch (scope, kind) {
        case (.spending, .spending), (.spending, .uncategorized), (.income, .income): isMove ? nil : id
        case (.spendingAndMoves, .spending), (.spendingAndMoves, .uncategorized): id
        default: nil
        }
    }
}
