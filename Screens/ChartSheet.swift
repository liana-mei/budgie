import BudgieCore
import Foundation

/// A stacked bar chart as the screen shows it: one series for each category in one place, with the same months across all of them.
struct ChartSheet: Redacted {
    struct Series: Identifiable, Equatable, Redacted {
        enum ID: Hashable {
            /// A category together with everything inside it.
            case all(RecordID<BudgetCategory>)
            /// Only what was put on the category itself.
            case own(RecordID<BudgetCategory>)
            /// Everything earned and everything spent, in the Net chart.
            case income, spending
        }

        let id: ID
        let name: String
        /// Nil shows as grey.
        let color: CategoryColor?
        /// It has others inside it.
        let canOpen: Bool
        /// Everything it adds up.
        let categories: Set<RecordID<BudgetCategory>>
        /// One for each of the sheet's months.
        var amounts: [Money]

        var total: Money { amounts.total() }
    }

    /// One block of one month's bar. The ends are dollars or percent, and only for drawing.
    struct Block: Identifiable, Equatable, Redacted {
        struct ID: Hashable {
            let series: Series.ID
            let month: BudgetMonth
        }

        let id: ID
        let amount: Money
        /// Of the month's amounts above zero. Nil below zero.
        let percent: Double?
        let from: Double
        let to: Double
    }

    let months: [BudgetMonth]
    /// In the order they are listed in Settings. Ones with nothing in these months are left out.
    let series: [Series]
    let blocks: [Block]
    /// What percentages can't show, because it was below zero that month.
    let leftOut: [Block.ID]

    var total: Money { series.map(\.total).total() }

    /// `opened` shows what is inside one category. `months` are in order, with none left out. `palette` is for categories with no color of their own.
    init(_ ledger: Ledger, _ scope: ChartScope, in opened: RecordID<BudgetCategory>? = nil, months: [BudgetMonth], inPercent: Bool = false,
         palette: [CategoryColor] = CategoryColor.standard) {
        let totals = ledger.chartTotals(scope)
        let places = ledger.categoryTree().filter { ($0.category.kind == .income) == (scope == .income) }
        let inside = Dictionary(grouping: places) { $0.category.parent }
        func everything(in id: RecordID<BudgetCategory>) -> [RecordID<BudgetCategory>] { [id] + (inside[id] ?? []).flatMap { everything(in: $0.id) } }

        let shown = inside[opened] ?? []
        // Inside a category, the ones without a color of their own would all look the same. Every place here counts, used or not,
        // so a category keeps its color when the months change.
        let chosen = shown.map { opened == nil ? $0.color : $0.category.color == .blank ? nil : $0.category.color }
        let outer = opened.flatMap { id in places.first { $0.id == id } }
        var spare = palette.filter { !chosen.contains($0) && $0 != outer?.color }[...]
        func add(_ id: Series.ID, _ name: String, _ color: CategoryColor?, canOpen: Bool = false, _ categories: [RecordID<BudgetCategory>]) -> Series {
            Series(id: id, name: name, color: color, canOpen: canOpen, categories: Set(categories),
                   amounts: months.map { month in categories.compactMap { totals[month]?[$0] }.total() })
        }
        var all = zip(shown, chosen).map { place, color in
            add(.all(place.id), place.category.name, color ?? spare.popFirst(), canOpen: inside[place.id] != nil, everything(in: place.id))
        }
        if let outer { all.append(add(.own(outer.id), "Other", outer.color, [outer.id])) }
        if opened == nil, scope != .income {
            let unsorted = BudgetCategory.uncategorized
            all.append(add(.own(unsorted.id), unsorted.name, nil, [unsorted.id]))
        }
        self.init(all, months, inPercent: inPercent)
    }

    /// Income above zero and spending below it, so the total is what was left. `spending` says what counts as spent.
    init(netOf ledger: Ledger, _ spending: ChartScope, months: [BudgetMonth]) {
        func add(_ id: Series.ID, _ name: String, _ scope: ChartScope) -> Series {
            let totals = ledger.chartTotals(scope)
            return Series(id: id, name: name, color: nil, canOpen: false, categories: Set(ledger.categories.keys), amounts: months.map { month in
                let total = (totals[month] ?? [:]).values.total()
                return scope == .income ? total : -total
            })
        }
        self.init([add(.income, "Income", .income), add(.spending, "Spending", spending)], months, inPercent: false)
    }

    private init(_ all: [Series], _ months: [BudgetMonth], inPercent: Bool) {
        self.months = months
        series = all.filter { $0.amounts.contains { $0 != .zero } }

        var blocks: [Block] = [], leftOut: [Block.ID] = []
        for (column, month) in months.enumerated() {
            let whole = series.map { max(.zero, $0.amounts[column]) }.total()
            // Added up in whole cents, so the blocks meet exactly.
            var up = Money.zero, down = Money.zero
            for one in series {
                let amount = one.amounts[column], id = Block.ID(series: one.id, month: month)
                guard amount != .zero else { continue }
                if inPercent, amount < .zero {
                    leftOut.append(id)
                    continue
                }
                let start = amount > .zero ? up : down, end = start + amount
                if amount > .zero { up = end } else { down = end }
                func place(_ money: Money) -> Double { inPercent ? Double(money.cents) * 100 / Double(whole.cents) : Double(money.cents) / 100 }
                blocks.append(Block(id: id, amount: amount, percent: amount > .zero ? Double(amount.cents) * 100 / Double(whole.cents) : nil,
                                    from: place(start), to: place(end)))
            }
        }
        (self.blocks, self.leftOut) = (blocks, leftOut)
    }

    /// Every series added up, for each month from the first with a block to the last. Months still to come have none.
    var totals: [(month: BudgetMonth, amount: Money)] {
        guard let first = blocks.first?.id.month, let last = blocks.last?.id.month else { return [] }
        return months.enumerated().filter { (first...last).contains($0.element) }.map { column, month in (month, series.map { $0.amounts[column] }.total()) }
    }

    /// The heights to label, evenly spaced. Goes below zero only if a block does.
    var ticks: [Double] {
        let ends = blocks.flatMap { [$0.from, $0.to] }, low = min(0, ends.min() ?? 0), high = max(0, ends.max() ?? 0)
        guard high > low else { return [0] }
        // The roundest step that gives about four.
        let rough = (high - low) / 4, size = pow(10, floor(log10(rough)))
        let step = ([1, 2, 2.5, 5].first { $0 * size >= rough } ?? 10) * size
        // A little slack, so 100% doesn't get a line above it.
        let first = Int((low / step + 1e-9).rounded(.down)), last = Int((high / step - 1e-9).rounded(.up))
        return (first...last).map { Double($0) * step }
    }

    subscript(id: Series.ID) -> Series? { series.first { $0.id == id } }

    /// What is drawn at this height in a month's bar.
    func block(in month: BudgetMonth, at height: Double) -> Block? {
        blocks.first { $0.id.month == month && (min($0.from, $0.to)...max($0.from, $0.to)).contains(height) }
    }
}
