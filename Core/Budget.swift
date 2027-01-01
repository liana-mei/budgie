/// One category in one month, or the money set aside for one card.
public struct BudgetRow: Equatable, Sendable, Redacted {
    public let carried: Money
    public let assigned: Money
    /// What left it, less what came back. For a card, payments less the purchases that were covered.
    public let spent: Money
    /// The part of an overspent category that became card debt. It doesn't reduce next month's Ready to Assign.
    public let cardOverspending: Money

    public var available: Money { carried + assigned - spent }
    /// The part that was paid with money you didn't have set aside. Next month's Ready to Assign pays for it.
    public var cashOverspending: Money { max(.zero, -available - cardOverspending) }
}

/// The budget at the end of one month. Only the assigned amounts are saved. The rest is worked out from the ledger.
public struct BudgetSummary: Equatable, Sendable, Redacted {
    public let month: BudgetMonth
    /// Every spending category, and the built-in one for what isn't categorized yet.
    public let categories: [RecordID<BudgetCategory>: BudgetRow]
    public let cards: [RecordID<Account>: BudgetRow]
    /// What each card owes. Negative if the bank owes you.
    public let owed: [RecordID<Account>: Money]
    public let income: Money
    /// Cash that new accounts already held. It can be assigned, but isn't income.
    public let openingCash: Money
    public let readyToAssign: Money
    public let assignedLater: Money

    /// Ready to Assign without the money already promised to later months.
    public var leftToAssign: Money { readyToAssign - assignedLater }

    /// How much more a card needs set aside to pay all it owes.
    public func shortfall(of card: RecordID<Account>) -> Money {
        max(.zero, (owed[card] ?? .zero) - max(.zero, cards[card]?.available ?? .zero))
    }
}

/// What one month's transactions did to the budget.
private struct BudgetActivity {
    var income = Money.zero
    var openingCash = Money.zero
    var cashSpending: [RecordID<BudgetCategory>: Money] = [:]
    var cardSpending: [RecordID<BudgetCategory>: [RecordID<Account>: Money]] = [:]
    /// Everything that changes what is set aside for a card, except purchases.
    var setAside: [RecordID<Account>: Money] = [:]
    var owed: [RecordID<Account>: Money] = [:]
}

extension Ledger {
    /// Every month from the start of the budget to `last`, in order. Empty if the budget hasn't started by then.
    public func budget(through last: BudgetMonth) -> [BudgetSummary] {
        guard let start = budgetStart, start <= last else { return [] }
        var ready = Money.zero
        var owed = accounts.filter { $0.value.kind.group == .credit }.mapValues { _ in Money.zero }
        var months: [BudgetMonth: BudgetActivity] = [:]
        let pending = pendingTransactions
        for entry in transactions.values where !entry.isDeleted && !pending.contains(entry.id) {
            let month = BudgetMonth(entry.date)
            if month >= start {
                if month <= last { record(entry, in: &months[month, default: .init()]) }
                continue
            }
            // Before the budget, only what the accounts held matters.
            for line in entry.lines {
                guard let id = line.account, let account = accounts[id] else { continue }
                switch account.kind.group {
                case .cash: ready += line.amount
                case .credit: owed[id, default: .zero] += -line.amount
                case .tracking: break
                }
            }
        }

        let assigned = Dictionary(grouping: self.assigned.filter { $0.key.month >= start }) { $0.key.month }
            .mapValues { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.target, $0.value) }) }
        var later = assigned.values.flatMap(\.values).total()
        let holding = categories.values.filter { $0.kind == .spending || $0.kind == .uncategorized }.map(\.id)
        var all: [BudgetSummary] = []
        for month in (start.number...last.number).map(BudgetMonth.init(number:)) {
            let activity = months[month] ?? .init(), assigned = assigned[month] ?? [:], before = all.last
            var setAside = activity.setAside
            var rows: [RecordID<BudgetCategory>: BudgetRow] = [:]
            for id in holding {
                let onCards = activity.cardSpending[id] ?? [:]
                let carried = max(.zero, before?.categories[id]?.available ?? .zero), given = assigned[.category(id)] ?? .zero
                let spent = (activity.cashSpending[id] ?? .zero) + onCards.values.total()
                let overspending = Self.share(max(.zero, spent - carried - given), among: onCards)
                for (card, amount) in onCards { setAside[card, default: .zero] += amount - (overspending[card] ?? .zero) }
                rows[id] = BudgetRow(carried: carried, assigned: given, spent: spent, cardOverspending: overspending.values.total())
            }
            var cards: [RecordID<Account>: BudgetRow] = [:]
            for id in owed.keys {
                cards[id] = BudgetRow(carried: max(.zero, before?.cards[id]?.available ?? .zero), assigned: assigned[.card(id)] ?? .zero,
                                      spent: -(setAside[id] ?? .zero), cardOverspending: .zero)
                owed[id, default: .zero] += activity.owed[id] ?? .zero
            }
            let given = assigned.values.total()
            later = later - given
            if let before { ready = ready - (Array(before.categories.values) + before.cards.values).map(\.cashOverspending).total() }
            ready = ready + activity.income + activity.openingCash - given
            all.append(BudgetSummary(month: month, categories: rows, cards: cards, owed: owed, income: activity.income,
                                     openingCash: activity.openingCash, readyToAssign: ready, assignedLater: later))
        }
        return all
    }

    /// What each category was used for in each month, even before the budget started. One is listed only in months it was used.
    public func spending(in wanted: ClosedRange<BudgetMonth>) -> [BudgetMonth: [RecordID<BudgetCategory>: Money]] {
        var months: [BudgetMonth: BudgetActivity] = [:]
        let pending = pendingTransactions
        for entry in transactions.values where !entry.isDeleted && !pending.contains(entry.id) {
            let month = BudgetMonth(entry.date)
            if wanted.contains(month) { record(entry, in: &months[month, default: .init()]) }
        }
        return months.mapValues { $0.cashSpending.merging($0.cardSpending.mapValues { $0.values.total() }, uniquingKeysWith: +) }
    }

    private func record(_ entry: LedgerTransaction, in month: inout BudgetActivity) {
        let inBudget = entry.lines.filter { $0.account.flatMap { accounts[$0]?.isInBudget } ?? false }
        // Tracking accounts can pay for things too. No budget money moves.
        guard !inBudget.isEmpty else { return }
        let onCards = inBudget.compactMap { line in line.account.flatMap { accounts[$0]?.kind.group == .credit ? (card: $0, amount: line.amount) : nil } }
        for (card, amount) in onCards { month.owed[card, default: .zero] += -amount }
        // Bought with one card and nothing else, so the category owes that card.
        let buyer = inBudget.count == 1 && entry.lines.contains { $0.category != nil } ? onCards.first?.card : nil
        for line in entry.lines {
            guard let id = line.category, let kind = categories[id]?.kind else { continue }
            switch kind {
            case .spending, .uncategorized:
                if let buyer { month.cardSpending[id, default: [:]][buyer, default: .zero] += line.amount } else {
                    month.cashSpending[id, default: .zero] += line.amount
                }
            case .income:
                month.income += -line.amount
                // Cashback pays off the card, so less has to be set aside.
                if let buyer { month.setAside[buyer, default: .zero] += line.amount }
            case .openingBalance:
                // Debt from before the budget changes nothing until money is assigned to it.
                if buyer == nil { month.openingCash += -line.amount }
            case .marketChange: break
            }
        }
        if buyer == nil {
            for (card, amount) in onCards { month.setAside[card, default: .zero] += -amount }
        }
    }

    /// Splits overspending between cards in proportion to what each one bought, to the cent. Cash counts as covered
    /// first, so the cards take all of it up to what they spent. Every device rounds the same way.
    private static func share(_ overspent: Money, among spending: [RecordID<Account>: Money]) -> [RecordID<Account>: Money] {
        let buyers = spending.filter { $0.value > .zero }.sorted { $0.key.uuid.uuidString < $1.key.uuid.uuidString }
        let total = buyers.map(\.value).total(), shared = min(overspent, total)
        guard shared > .zero else { return [:] }
        var shares: [RecordID<Account>: Money] = [:]
        var bought = Money.zero, given = Money.zero
        for (card, amount) in buyers {
            bought += amount
            // Full width, because multiplying two large amounts could overflow.
            let upToHere = Money(cents: total.cents.dividingFullWidth(shared.cents.multipliedFullWidth(by: bought.cents)).quotient)
            shares[card] = upToHere - given
            given = upToHere
        }
        return shares
    }
}
