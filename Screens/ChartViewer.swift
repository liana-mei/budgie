import BudgieCore
import Combine

/// Part of a chart, for listing its transactions.
struct ChartPart: Equatable, Redacted {
    /// Such as "Food, March 2001".
    let title: String
    let scope: ChartScope
    let categories: Set<RecordID<BudgetCategory>>
    let months: ClosedRange<BudgetMonth>
}

/// What the Charts screen is showing.
@MainActor
final class ChartViewer: ObservableObject {
    enum Kind: String, CaseIterable, Identifiable {
        case spending = "Spending", income = "Income", net = "Net"

        var id: Self { self }
    }

    enum Span: String, CaseIterable, Identifiable {
        case twelveMonths = "Last 12 Months", year = "This Year", all = "All Time"

        var id: Self { self }
    }

    @Published private(set) var sheet: ChartSheet
    @Published var kind = Kind.spending { didSet { if kind != oldValue { opened = nil } } }
    @Published var span = Span.twelveMonths { didSet { refresh() } }
    @Published var inPercent = false { didSet { refresh() } }
    /// Counts money moved to tracking accounts as spending.
    @Published var includesMoves = false { didSet { refresh() } }
    /// The category whose insides are shown. Nil for the top.
    @Published private(set) var opened: RecordID<BudgetCategory>? { didSet { refresh() } }

    private let ledger: () -> Ledger
    private let palette: () -> [CategoryColor]
    private let today: () -> CalendarDay
    private let list: (ChartPart) -> Void

    /// `list` shows the transactions behind part of a chart.
    init(ledger: @escaping () -> Ledger, palette: @escaping () -> [CategoryColor] = { CategoryColor.standard }, today: @escaping () -> CalendarDay,
         list: @escaping (ChartPart) -> Void) {
        self.ledger = ledger
        self.palette = palette
        self.today = today
        self.list = list
        sheet = ChartSheet(Ledger(), .spending, months: [])
    }

    private var spending: ChartScope { includesMoves ? .spendingAndMoves : .spending }
    private var scopes: [ChartScope] {
        switch kind {
        case .spending: [spending]
        case .income: [.income]
        case .net: [.income, spending]
        }
    }
    /// Where the chart is, such as "Food › Groceries". Nil at the top.
    var path: String? { opened.flatMap { id in ledger().categoryTree().first { $0.id == id }?.path } }

    func refresh() {
        let ledger = ledger()
        // Perhaps gone after a restore.
        if let opened, ledger.categories[opened] == nil { return self.opened = nil }
        let months = months(ledger)
        sheet = kind == .net ? ChartSheet(netOf: ledger, spending, months: months)
            : ChartSheet(ledger, scopes[0], in: opened, months: months, inPercent: inPercent, palette: palette())
    }

    private func months(_ ledger: Ledger) -> [BudgetMonth] {
        let now = BudgetMonth(today())
        let (first, last): (BudgetMonth, BudgetMonth)
        switch span {
        case .twelveMonths: (first, last) = (now.adding(-11), now)
        case .year:
            first = now.adding(1 - now.firstDay.month)
            last = first.adding(11)
        case .all:
            let used = scopes.flatMap { ledger.chartTotals($0).keys }
            (first, last) = (min(used.min() ?? now, now), max(used.max() ?? now, now))
        }
        return Array(sequence(first: first) { $0 < last ? $0.adding(1) : nil })
    }

    func open(_ series: ChartSheet.Series) {
        if case .all(let id) = series.id, series.canOpen { opened = id }
    }

    func goUp() { opened = opened.flatMap { ledger().categories[$0]?.parent } }

    /// Lists a series' transactions, for one month or all that are shown.
    func list(_ id: ChartSheet.Series.ID, in month: BudgetMonth? = nil) {
        guard let series = sheet[id], let first = sheet.months.first, let last = sheet.months.last else { return }
        let months = month.map { $0...$0 } ?? first...last
        // "Other" says nothing by itself.
        var name = series.name
        if case .own(let own) = id, own == opened { name = "\(ledger().label(of: own)), \(name)" }
        let when = months.lowerBound == months.upperBound ? months.lowerBound.title : "\(months.lowerBound.title) – \(months.upperBound.title)"
        let scope = switch id {
        case .income: ChartScope.income
        case .spending: spending
        case .all, .own: scopes[0]
        }
        list(ChartPart(title: "\(name), \(when)", scope: scope, categories: series.categories, months: months))
    }
}
