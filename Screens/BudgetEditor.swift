import BudgieCore
import Combine

/// The Budget screen's months, and the assigned amount being typed.
@MainActor
final class BudgetEditor: ObservableObject {
    enum Span: String, CaseIterable, Identifiable {
        case month = "1 Month", threeMonths = "3 Months", twelveMonths = "Last 12 Months", year = "This Year"

        var id: Self { self }
    }

    /// A change to a month that is over, waiting for a yes.
    struct PastChange: Redacted {
        let slot: BudgetSlot
        let amount: Money
        /// Where the cursor goes afterwards.
        let next: BudgetSlot?
        let message: String
    }

    /// Nil until the budget has started.
    @Published private(set) var sheet: BudgetSheet?
    @Published private(set) var span = Span.month
    /// Adds the months up instead of showing each. One month is never added up.
    @Published private(set) var isTotal = false
    /// The last month shown. With a whole year, any month in it.
    @Published private(set) var month: BudgetMonth
    @Published private(set) var open: BudgetSlot?
    @Published private(set) var text = ""
    @Published private(set) var problem: String?
    /// A new number puts the cursor in the open box.
    @Published private(set) var focusRequest = 0
    @Published var confirming: PastChange?

    private var savedText = ""
    private let ledger: () -> Ledger
    private let save: ((inout Ledger) throws -> Void) throws -> Void
    private let record: (LedgerStep) -> Void
    private let begin: () throws -> Void
    private let today: () -> CalendarDay

    /// `save` must throw if the change wasn't saved. `record` makes a saved change undoable. `begin` starts a budget.
    init(ledger: @escaping () -> Ledger, save: @escaping ((inout Ledger) throws -> Void) throws -> Void, record: @escaping (LedgerStep) -> Void,
         begin: @escaping () throws -> Void, today: @escaping () -> CalendarDay) {
        self.ledger = ledger
        self.save = save
        self.record = record
        self.begin = begin
        self.today = today
        month = BudgetMonth(today())
    }

    var thisMonth: BudgetMonth { BudgetMonth(today()) }

    // MARK: Months

    private var wanted: [BudgetMonth] {
        let january = month.adding(1 - month.firstDay.month)
        let (first, count) = switch span {
        case .month: (month, 1)
        case .threeMonths: (month.adding(-2), 3)
        case .twelveMonths: (month.adding(-11), 12)
        case .year: (january, 12)
        }
        return (0..<count).map { first.adding($0) }
    }

    var title: String {
        guard span != .year else { return String(month.firstDay.year) }
        return span == .month ? month.title : "\(wanted[0].title) – \(month.title)"
    }

    var isNow: Bool { span == .year ? month.firstDay.year == thisMonth.firstDay.year : month == thisMonth }
    var canGoBack: Bool { ledger().budgetStart.map { wanted[0] > $0 } ?? false }
    /// Up to a year ahead.
    var canGoForward: Bool { next <= thisMonth.adding(12) }

    private var next: BudgetMonth { span == .year ? wanted[11].adding(1) : month.adding(1) }

    func goBack() { if canGoBack { show(span, span == .year ? wanted[0].adding(-1) : month.adding(-1)) } }
    func goForward() { if canGoForward { show(span, next) } }
    func goToNow() { show(span, thisMonth) }

    /// "Last" and "this" count from today.
    func choose(_ new: Span) { show(new, new == .twelveMonths || new == .year ? thisMonth : month) }

    func addUp(_ isTotal: Bool) {
        guard leave() else { return }
        self.isTotal = isTotal
        refresh()
    }

    private func show(_ span: Span, _ month: BudgetMonth) {
        guard leave() else { return }
        self.span = span
        self.month = month
        refresh()
    }

    /// The ledger or the months changed.
    func refresh() {
        let ledger = ledger()
        if let start = ledger.budgetStart, wanted[wanted.count - 1] < start { month = start }
        sheet = BudgetSheet(ledger, months: wanted, today: thisMonth, isTotal: isTotal && span != .month)
        guard let open else { return }
        guard sheet?.slots(in: open.month).contains(open) == true else { return close() }
        // Perhaps changed by undo.
        if text == savedText { load(open) }
    }

    /// For a ledger from before there was a budget.
    func start() {
        do { try begin() } catch { problem = RegisterEditor.message(error) }
    }

    func reset() {
        close()
        confirming = nil
        month = thisMonth
    }

    // MARK: Assigning

    func edit(_ slot: BudgetSlot) {
        if slot != open { finish(then: slot) }
    }

    func type(_ new: String) {
        text = new
        problem = nil
    }

    func command(_ command: RegisterEditor.Command) -> Bool {
        switch command {
        case .next, .down: finish(then: neighbor(1))
        case .previous, .up: finish(then: neighbor(-1))
        case .submit: finish()
        case .cancel: close()
        case .delete: return false
        }
        return true
    }

    /// Before going somewhere else. Returns false if the amount still needs fixing or a yes.
    func leave() -> Bool { finish() }

    func close() {
        open = nil
        text = ""
        savedText = ""
        problem = nil
    }

    func confirm(_ change: PastChange) {
        if assign(change.amount, to: change.slot) { move(to: change.next) }
    }

    private func neighbor(_ step: Int) -> BudgetSlot? {
        guard let open, let slots = sheet?.slots(in: open.month), let index = slots.firstIndex(of: open) else { return nil }
        return slots.indices.contains(index + step) ? slots[index + step] : nil
    }

    private func move(to slot: BudgetSlot?) {
        guard let slot else { return close() }
        open = slot
        load(slot)
        problem = nil
        focusRequest += 1
    }

    private func load(_ slot: BudgetSlot) {
        let amount = assigned(slot)
        savedText = amount == .zero ? "" : amount.plain
        text = savedText
    }

    private func assigned(_ slot: BudgetSlot) -> Money { ledger().assigned[slot] ?? .zero }

    /// Saves what was typed, then opens the next box. An empty box means nothing is assigned.
    @discardableResult
    private func finish(then next: BudgetSlot? = nil) -> Bool {
        guard let open, text != savedText else {
            move(to: next)
            return true
        }
        let isEmpty = text.allSatisfy(\.isWhitespace)
        guard let amount = isEmpty ? .zero : Money(typed: text) else { return refuse("Type an amount, such as 12.50.") }
        guard amount != assigned(open) else {
            move(to: next)
            return true
        }
        if open.month < thisMonth {
            do { confirming = PastChange(slot: open, amount: amount, next: next, message: try preview(amount, open)) } catch {
                return refuse(RegisterEditor.message(error))
            }
            return false
        }
        guard assign(amount, to: open) else { return false }
        move(to: next)
        return true
    }

    private func refuse(_ message: String) -> Bool {
        problem = message
        focusRequest += 1
        return false
    }

    private func assign(_ amount: Money, to slot: BudgetSlot) -> Bool {
        let old = assigned(slot)
        do { try save { try $0.assign(amount, to: slot) } } catch { return refuse(RegisterEditor.message(error)) }
        record(LedgerStep(name: "Assign Money") { try $0.assign(old, to: slot) } redo: { try $0.assign(amount, to: slot) })
        return true
    }

    /// What a change to an earlier month would do to this one.
    private func preview(_ amount: Money, _ slot: BudgetSlot) throws -> String {
        let old = ledger()
        var new = old
        try new.assign(amount, to: slot)
        guard let before = old.budget(through: thisMonth).last, let after = new.budget(through: thisMonth).last else { throw LedgerError.beforeBudget }
        func name(_ target: BudgetSlot.Target) -> String {
            switch target {
            case .category(let id): old.label(of: id)
            case .card(let id): old.accounts[id]?.name ?? ""
            }
        }
        var moves = [("Ready to Assign", before.leftToAssign, after.leftToAssign)]
        if case .category(let id) = slot.target, let was = before.categories[id], let now = after.categories[id] {
            moves.append(("\(name(slot.target)) available", was.available, now.available))
        }
        // Covering a card purchase also sets money aside for that card.
        moves += before.cards.map { ("\(name(.card($0))) available", $1.available, after.cards[$0]?.available ?? .zero) }.sorted { $0.0 < $1.0 }
        let lines = moves.filter { $0.1 != $0.2 }.map { "\($0.0): \($0.1.dollars) → \($0.2.dollars)" }
        return "\(name(slot.target)), assigned: \(assigned(slot).dollars) → \(amount.dollars)\n\n"
            + (lines.isEmpty ? "Nothing changes in \(thisMonth.title)." : "In \(thisMonth.title):\n" + lines.joined(separator: "\n"))
    }
}
