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
        /// What a card still needs to pay all it owes, in the last month shown.
        var shortfall = Money.zero
    }

    let months: [BudgetMonth]
    let categories: [Line]
    let cards: [Line]
    /// Always today's figure, whichever months are shown, because that is the money there is to give out.
    let readyToAssign: Money

    /// Nil if the budget hasn't started. Months before its start are left out.
    init?(_ ledger: Ledger, months wanted: [BudgetMonth], today: BudgetMonth) {
        guard let start = ledger.budgetStart, let last = wanted.last else { return nil }
        let all = ledger.budget(through: max(last, today, start))
        let shown = all.filter { wanted.contains($0.month) }
        months = shown.map(\.month)
        readyToAssign = (all.first { $0.month == today } ?? all[0]).leftToAssign

        func amounts(_ id: RecordID<BudgetCategory>) -> [Amounts] { shown.map { Amounts($0.categories[id]) } }
        let places = ledger.categoryTree().filter { $0.category.kind == .spending }
        let inside = Dictionary(grouping: places) { $0.category.parent }
        var lines: [Line] = []
        /// Adds a category and what is inside it, and returns their total.
        func add(_ place: CategoryPlace) -> [Amounts] {
            let own = amounts(place.id), spot = lines.count
            var total = own
            for inner in inside[place.id] ?? [] {
                for (month, amount) in add(inner).enumerated() { total[month] += amount }
            }
            let isParent = lines.count > spot, isArchived = place.category.isArchived
            // An archived category matters only while it still holds money or was used.
            guard isParent || !isArchived || own.contains(where: { $0 != Amounts() }) else { return total }
            if isParent {
                lines.insert(Line(id: .category(place.id), name: "\(place.category.name) only", depth: place.depth + 1, color: place.color,
                                  isArchived: isArchived, target: .category(place.id), amounts: own), at: spot)
            }
            lines.insert(Line(id: isParent ? .total(place.id) : .category(place.id), name: place.category.name, depth: place.depth, color: place.color,
                              isArchived: isArchived, target: isParent ? nil : .category(place.id), amounts: total), at: spot)
            return total
        }
        for place in places where place.depth == 0 { _ = add(place) }

        let unsorted = amounts(BudgetCategory.uncategorized.id)
        if unsorted.contains(where: { $0 != Amounts() }) {
            lines.insert(Line(id: .category(BudgetCategory.uncategorized.id), name: BudgetCategory.uncategorized.name, amounts: unsorted), at: 0)
        }
        categories = lines
        cards = ledger.accounts.values.filter { $0.kind.group == .credit }
            .sorted { ($0.name, $0.id.uuid.uuidString) < ($1.name, $1.id.uuid.uuidString) }
            .compactMap { card in
                let amounts = shown.map { Amounts($0.cards[card.id]) }, shortfall = shown.last?.shortfall(of: card.id) ?? .zero
                guard !card.isArchived || shortfall != .zero || amounts.contains(where: { $0 != Amounts() }) else { return nil }
                return Line(id: .card(card.id), name: card.name, isArchived: card.isArchived, target: .card(card.id), amounts: amounts, shortfall: shortfall)
            }
    }

    /// Everywhere money can be assigned in one month, from top to bottom.
    func slots(in month: BudgetMonth) -> [BudgetSlot] {
        (categories + cards).compactMap { $0.target.map { BudgetSlot($0, month) } }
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
