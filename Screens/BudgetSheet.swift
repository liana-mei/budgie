import BudgieCore

/// The budget as the screen lists it: one line for each category and card, with the same months across every line.
struct BudgetSheet: Redacted {
    struct Amounts: Equatable, Redacted {
        var assigned = Money.zero
        /// For a card, what its bill was paid less what was set aside by buying with it.
        var spent = Money.zero
        var available = Money.zero

        static func += (a: inout Amounts, b: Amounts) {
            a.assigned += b.assigned
            a.spent += b.spent
            a.available += b.available
        }
    }

    struct Line: Identifiable, Equatable, Redacted {
        enum ID: Hashable {
            /// A category together with everything inside it.
            case total(RecordID<BudgetCategory>)
            case category(RecordID<BudgetCategory>)
            case card(RecordID<Account>)
        }

        let id: ID
        let name: String
        var depth = 0
        var color: CategoryColor?
        var isArchived = false
        /// Nil where money can't be assigned.
        var target: BudgetSlot.Target?
        /// One for each of the sheet's months.
        let amounts: [Amounts]
        /// What a card still needs to pay all it owes, in the last month shown. For a total, in the month its Available is from.
        var shortfall = Money.zero
        /// Whose own money this is, for "Other".
        var parent: String?

        /// Makes sense on its own, for VoiceOver.
        var fullName: String { parent.map { "\($0), \(name)" } ?? name }
    }

    /// A month, or all of them added up.
    struct Column: Hashable {
        /// Nil for a total.
        let month: BudgetMonth?
        /// Before the budget started, there is only spending to show.
        let isBudgeted: Bool
    }

    let columns: [Column]
    /// For a total, the month its Available is from. What is left can't be added up across months.
    let availableAsOf: BudgetMonth?
    let categories: [Line]
    let cards: [Line]
    /// Always today's figure, whichever months are shown, because that is the money there is to give out.
    let readyToAssign: Money

    /// `months` are in order, with none left out. Nil if the budget hasn't started.
    init?(_ ledger: Ledger, months: [BudgetMonth], today: BudgetMonth, isTotal: Bool = false) {
        guard let start = ledger.budgetStart, let first = months.first, let last = months.last else { return nil }
        let all = ledger.budget(through: max(last, today, start)), byMonth = Dictionary(uniqueKeysWithValues: all.map { ($0.month, $0) })
        let used = ledger.spending(in: first...last), now = months.contains(today) && today >= start ? today : last
        columns = isTotal ? [Column(month: nil, isBudgeted: last >= start)] : months.map { Column(month: $0, isBudgeted: $0 >= start) }
        availableAsOf = isTotal ? now : nil
        readyToAssign = (byMonth[today] ?? all[0]).leftToAssign

        func each(_ amounts: (BudgetMonth) -> Amounts) -> [Amounts] {
            guard isTotal else { return months.map(amounts) }
            var total = Amounts()
            for month in months { total += amounts(month) }
            total.available = amounts(now).available
            return [total]
        }
        func amounts(_ id: RecordID<BudgetCategory>) -> [Amounts] {
            each { month in byMonth[month].map { Amounts($0.categories[id]) } ?? Amounts(spent: used[month]?[id] ?? .zero) }
        }
        let places = ledger.categoryTree().filter { $0.category.kind == .spending }
        let inside = Dictionary(grouping: places) { $0.category.parent }
        var lines: [Line] = []
        /// Adds a category and what is inside it, and returns their total.
        func add(_ place: CategoryPlace) -> [Amounts] {
            let own = amounts(place.id), spot = lines.count
            var total = own
            for inner in inside[place.id] ?? [] {
                for (column, amount) in add(inner).enumerated() { total[column] += amount }
            }
            let isParent = lines.count > spot, isArchived = place.category.isArchived
            let isUsed = used.values.contains { $0[place.id] != nil } || own.contains { $0 != Amounts() }
            guard isParent || !isArchived || isUsed else { return total }
            // Its own money is listed only if it was used or still holds some. Otherwise the total wouldn't add up.
            if isParent, isUsed {
                lines.append(Line(id: .category(place.id), name: "Other", depth: place.depth + 1, color: place.color, isArchived: isArchived,
                                  target: .category(place.id), amounts: own, parent: place.category.name))
            }
            lines.insert(Line(id: isParent ? .total(place.id) : .category(place.id), name: place.category.name, depth: place.depth, color: place.color,
                              isArchived: isArchived, target: isParent ? nil : .category(place.id), amounts: total), at: spot)
            return total
        }
        for place in places where place.depth == 0 { _ = add(place) }

        let unsorted = BudgetCategory.uncategorized, unsortedAmounts = amounts(unsorted.id)
        if unsortedAmounts.contains(where: { $0 != Amounts() }) {
            lines.insert(Line(id: .category(unsorted.id), name: unsorted.name, amounts: unsortedAmounts), at: 0)
        }
        categories = lines
        cards = ledger.accounts.values.filter { $0.kind.group == .credit }
            .sorted { ($0.name, $0.id.uuid.uuidString) < ($1.name, $1.id.uuid.uuidString) }
            .compactMap { card in
                let amounts = each { Amounts(byMonth[$0]?.cards[card.id]) }, shortfall = byMonth[isTotal ? now : last]?.shortfall(of: card.id) ?? .zero
                guard !card.isArchived || shortfall != .zero || amounts.contains(where: { $0 != Amounts() }) else { return nil }
                return Line(id: .card(card.id), name: card.name, isArchived: card.isArchived, target: .card(card.id), amounts: amounts, shortfall: shortfall)
            }
    }

    /// Everywhere money can be assigned in one month, from top to bottom.
    func slots(in month: BudgetMonth) -> [BudgetSlot] {
        guard columns.contains(Column(month: month, isBudgeted: true)) else { return [] }
        return (categories + cards).compactMap { $0.target.map { BudgetSlot($0, month) } }
    }

    /// How many characters the longest amount has.
    var longestAmount: Int {
        (categories + cards).flatMap(\.amounts).flatMap { [$0.assigned, $0.spent, $0.available] }.map(\.dollars.count).max() ?? 0
    }
}

private extension BudgetSheet.Amounts {
    init(_ row: BudgetRow?) {
        if let row { self.init(assigned: row.assigned, spent: row.spent, available: row.available) } else { self.init() }
    }
}

extension BudgetMonth {
    /// Such as "January 2001".
    var title: String { "\(DateStyle.months[firstDay.month - 1]) \(firstDay.year)" }
}
