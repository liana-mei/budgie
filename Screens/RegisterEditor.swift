import BudgieCore
import Combine
import Foundation

/// Typing in the register: which row is open, where the cursor is, what is suggested, and undo.
@MainActor
final class RegisterEditor: ObservableObject {
    enum Target: Equatable {
        case new
        case row(RegisterRow.ID)
    }

    enum Command {
        case next, previous, up, down, submit, cancel, delete
    }

    struct Suggestion: Identifiable, Equatable, Redacted {
        enum Value: Hashable, Redacted {
            case payee(String)
            case account(RecordID<Account>)
            case choice(TransactionDraft.Choice)
            case newCategory
        }
        let value: Value
        /// What goes in the box.
        let name: String
        var category: CategoryPlace?
        var id: Value { value }
        var shown: String { category?.path ?? name }
        /// Typing "transfer" still finds these, though only a symbol is shown.
        var spoken: String { if case .choice(.transfer) = value { name.spellingOutTransfers } else { name } }
    }

    /// The panel behind "+ New Category", and the box it fills in.
    struct NewCategory: Redacted {
        let place: EntryPlace
        var form: CategoryForm
    }

    /// Asks for the cursor. A new value each time, so asking twice for the same box still works.
    struct Focus: Equatable {
        var place: EntryPlace?
        var request = 0
    }

    @Published private(set) var target: Target?
    @Published private(set) var draft: TransactionDraft?
    @Published private(set) var focus = Focus()
    @Published private(set) var suggestions: [Suggestion] = []
    @Published private(set) var highlighted: Int?
    @Published private(set) var problem: String?
    @Published private(set) var selected: RegisterRow.ID?
    /// Several rows to approve together. Empty when only one is selected.
    @Published private(set) var picked: Set<RegisterRow.ID> = []
    @Published var newCategory: NewCategory? {
        didSet { if newCategory != nil { closeSource() } }
    }
    /// The transaction whose source is in the side panel. The panel for a new category takes its place.
    @Published private(set) var shownSource: RecordID<LedgerTransaction>?

    /// The account whose register is on screen, or nil for all of them.
    var account: RecordID<Account>?
    var showsAccount: Bool { account == nil }
    /// The window's own, so Command-Z works as it does everywhere else.
    weak var undoManager: UndoManager?

    /// What Command-Z reaches from inside a box. Nothing while an old row has unsaved changes, since undoing would close it.
    var undoFromBoxes: UndoManager? {
        if case .row = target, draft != start { return nil }
        return undoManager
    }

    private let ledger: () -> Ledger
    private let save: ((inout Ledger) throws -> Void) throws -> Void
    private let columns: () -> AmountColumns
    private let hidden: (_ showsAccount: Bool) -> Set<RegisterColumn>
    private let dates: () -> DateStyle
    private let today: () -> CalendarDay
    private let report: (String) -> Void

    private var start: TransactionDraft?
    /// What the bank said about the open row.
    private var imported: BankRow?
    /// Set between a failed undo or redo and the step back that makes it available again.
    private var isSteppingBack = false
    private var boxes: [EntryPlace: @MainActor (String) -> Bool] = [:]
    private var listTakesKeys: @MainActor () -> Void = {}
    private var payees: [String] = []
    /// The date of the row just saved, for the one that opens after it.
    private var lastDate: CalendarDay?
    private var lastAccount: RecordID<Account>?

    /// `save` must throw if the change wasn't saved. `report` shows a message when no row is open.
    init(ledger: @escaping () -> Ledger, save: @escaping ((inout Ledger) throws -> Void) throws -> Void,
         columns: @escaping () -> AmountColumns, hidden: @escaping (_ showsAccount: Bool) -> Set<RegisterColumn> = { _ in [] }, dates: @escaping () -> DateStyle, today: @escaping () -> CalendarDay, report: @escaping (String) -> Void) {
        self.ledger = ledger
        self.save = save
        self.columns = columns
        self.hidden = hidden
        self.dates = dates
        self.today = today
        self.report = report
    }

    // MARK: Opening and closing a row

    /// Starts with today's date, unless this also saves a new row, which the next one then follows.
    func beginNew() {
        let isFollowing = target == .new && draft != start
        guard leave() else { return }
        if !isFollowing { lastDate = nil }
        openNew()
    }

    private func openNew() {
        let ledger = ledger()
        if let account, ledger.accounts[account]?.isArchived == true {
            return report("This account is archived. To add a transaction, edit the account and turn off Archived.")
        }
        let usual = account ?? lastAccount
        open(TransactionDraft(date: lastDate ?? today(), account: usual.flatMap { ledger.accounts[$0]?.isArchived == false ? $0 : nil }, in: ledger, dates: dates()),
             as: .new, at: .date)
    }

    func beginEditing(_ id: RegisterRow.ID, at place: EntryPlace = .payee) {
        guard target != .row(id), leave() else { return }
        let ledger = ledger()
        guard let transaction = ledger.transactions[id.transaction], !transaction.isDeleted else { return }
        guard let draft = TransactionDraft(transaction, from: id.account, in: ledger, dates: dates()) else {
            return report("This transfer involves more than two accounts, so it can't be edited here.")
        }
        selected = id
        // The final version comes first. A transfer can have a row from each bank.
        imported = ledger.source(of: id.transaction)?.records.first { $0.row.account == id.account }?.row
        open(draft, as: .row(id), at: place)
    }

    private func open(_ draft: TransactionDraft, as target: Target, at place: EntryPlace) {
        var latest: [String: CalendarDay] = [:]
        for transaction in ledger().transactions.values where !transaction.isDeleted && !transaction.payee.isEmpty {
            latest[transaction.payee] = max(latest[transaction.payee] ?? transaction.date, transaction.date)
        }
        payees = latest.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
        self.draft = draft
        start = draft
        self.target = target
        problem = nil
        move(to: place)
    }

    func cancel() {
        target = nil
        draft = nil
        start = nil
        imported = nil
        problem = nil
        newCategory = nil
        suggest([])
        // Boxes for split lines never come back. The others are reused.
        boxes = boxes.filter { if case .part = $0.key { false } else { true } }
        move(to: nil)
    }

    /// Before going somewhere else. An untouched row just closes and a finished one is saved.
    /// Returns false if the row still needs fixing, and leaves it open.
    func leave() -> Bool {
        guard target != nil else { return true }
        if draft == start {
            cancel()
            return true
        }
        return commit(thenNew: false)
    }

    /// Forgets everything, for when the whole ledger is replaced.
    func reset() {
        cancel()
        selected = nil
        closeSource()
        lastDate = nil
        lastAccount = nil
        isSteppingBack = false
        undoManager?.removeAllActions(withTarget: self)
    }

    // MARK: The list

    func select(_ id: RegisterRow.ID?) {
        selected = id
        picked = []
        // The panel can cover the column that opens it, so it follows the selection.
        if shownSource != nil { shownSource = id?.transaction }
        if target == nil { move(to: nil) }
    }

    /// Command-click adds or removes one row, and Shift-click takes everything from the selected one to this one.
    /// Only rows to review can be picked together.
    func pick(_ id: RegisterRow.ID, in rows: [RegisterRow], isRange: Bool) {
        let waiting = rows.filter(\.isToReview).map(\.id)
        guard let end = waiting.firstIndex(of: id), let selected, let start = waiting.firstIndex(of: selected) else { return select(id) }
        var new = picked.isEmpty ? [selected] : picked
        if isRange { new = Set(waiting[min(start, end)...max(start, end)]) } else if new.contains(id) { new.remove(id) } else { new.insert(id) }
        if new.count > 1 {
            picked = new
            if !new.contains(selected) { self.selected = waiting.first(where: new.contains) }
        } else { select(new.first) }
    }

    func showSource(of id: RegisterRow.ID) {
        select(id)
        if newCategory == nil { shownSource = id.transaction }
    }

    func closeSource() { shownSource = nil }

    func listCommand(_ command: Command, rows: [RegisterRow]) -> Bool {
        guard target == nil else { return false }
        let index = rows.firstIndex { $0.id == selected }
        switch command {
        case .up: if let index, index > 0 { select(rows[index - 1].id) } else if index == nil { select(rows.first?.id) }
        case .down: if let index, index + 1 < rows.count { select(rows[index + 1].id) } else if index == nil { select(rows.first?.id) }
        case .submit: if index != nil, let selected { beginEditing(selected) }
        case .delete:
            guard let index else { return false }
            delete(rows[index].id)
            // The next row down takes its place, unless the delete failed.
            if ledger().transactions[rows[index].id.transaction]?.isDeleted == true {
                let left = rows.filter { $0.id.transaction != rows[index].id.transaction }
                select(left.isEmpty ? nil : left[min(index, left.count - 1)].id)
            }
        default: return false
        }
        return true
    }

    // MARK: Reviewing

    /// The next row to review is selected afterwards, where they have a section of their own.
    func approve(_ ids: Set<RegisterRow.ID>, in rows: [RegisterRow]) {
        let entries = Set(ids.map(\.transaction))
        guard closeRow(ifIn: entries) else { return }
        let change = ledger().approving(entries)
        guard !change.isEmpty, attempt(entries.count == 1 ? "Approve Transaction" : "Approve Transactions", [change]) else { return }
        guard showsAccount, let selected, entries.contains(selected.transaction) else { return picked = [] }
        let waiting = rows.filter(\.isToReview), index = waiting.firstIndex { $0.id == selected } ?? 0
        let isLeft = { (row: RegisterRow) in !entries.contains(row.id.transaction) }
        select((waiting[index...].first(where: isLeft) ?? waiting.last(where: isLeft))?.id)
    }

    func join(_ match: Match) {
        guard closeRow(ifIn: [match.kept, match.absorbed]) else { return }
        do {
            let change = try ledger().joining(match)
            guard attempt("Match Transactions", [change]) else { return }
        } catch { return report(Self.message(error)) }
        // The other one is gone.
        if let account = ledger().transactions[match.kept]?.lines.lazy.compactMap(\.account).first { select(.init(transaction: match.kept, account: account)) }
    }

    /// Everything that was joined to it, or only what came with one of the bank's rows.
    func separate(_ id: RecordID<LedgerTransaction>, only row: RecordID<BankRow>? = nil) {
        guard closeRow(ifIn: [id]) else { return }
        do {
            let changes = try row.map { [try ledger().separating($0)] } ?? ledger().separating(everythingIn: id)
            if !changes.isEmpty { _ = attempt("Separate Transactions", changes) }
        } catch { report(Self.message(error)) }
    }

    private func closeRow(ifIn entries: Set<RecordID<LedgerTransaction>>) -> Bool {
        if case .row(let open) = target, entries.contains(open.transaction) { return leave() }
        return true
    }

    private func attempt(_ name: String, _ changes: [ReviewChange]) -> Bool {
        do {
            try apply(name, { for change in changes { try $0.apply(change) } }, undo: { for change in changes.reversed() { try $0.undo(change) } })
            return true
        } catch {
            report(Self.message(error))
            return false
        }
    }

    func delete(_ id: RegisterRow.ID) {
        if case .row(let open) = target, open.transaction == id.transaction { cancel() }
        do {
            try apply("Delete Transaction",
                      { try $0.setDeleted(true, id.transaction) },
                      undo: { try $0.setDeleted(false, id.transaction) })
        } catch { report(Self.message(error)) }
    }

    // MARK: Saving and undo

    @discardableResult
    func commit(thenNew: Bool = true) -> Bool {
        guard let draft, target != nil else { return false }
        // Parts left out of an old row's date come from that row, so "3/6" can't move it to another year.
        let near = draft.original?.date ?? lastDate ?? today()
        do {
            let new = try draft.transaction(columns(), near: near, today: today(), enteredAt: .now, in: ledger())
            if let old = draft.original {
                if draft != start {
                    // Saying what it was for is approving it.
                    let review = Self.isSorted(new, since: old) ? ledger().approving([new.id]) : ReviewChange.none
                    try apply("Edit Transaction", { try $0.update(new); try $0.apply(review) }, undo: { try $0.undo(review); try $0.restore(old) },
                              redo: { try $0.restore(new); try $0.apply(review) })
                }
            } else {
                try apply("Add Transaction", { try $0.add(new) }, undo: { try $0.setDeleted(true, new.id) }, redo: { try $0.setDeleted(false, new.id) })
                lastDate = new.date
                lastAccount = draft.account
            }
            let wasNew = target == .new
            selected = draft.account.map { .init(transaction: new.id, account: $0) }
            cancel()
            if wasNew && thenNew { openNew() }
            return true
        } catch let error as EntryProblem {
            problem = error.message
            move(to: error.place)
        } catch {
            problem = Self.message(error)
        }
        return false
    }

    /// A category, or the other account of a transfer, was chosen.
    private static func isSorted(_ new: LedgerTransaction, since old: LedgerTransaction) -> Bool {
        func targets(_ entry: LedgerTransaction) -> ([RecordID<BudgetCategory>], Int) { (entry.lines.compactMap(\.category), entry.lines.compactMap(\.account).count) }
        let (categories, accounts) = targets(new)
        return !categories.contains(BudgetCategory.uncategorized.id) && (categories, accounts) != targets(old)
    }

    private typealias Change = (inout Ledger) throws -> Void

    private func apply(_ name: String, _ change: @escaping Change, undo: @escaping Change, redo: Change? = nil) throws {
        try save(change)
        // The failed step is no longer on top, so stepping back now would change something else.
        isSteppingBack = false
        registerUndo(name, change, undo: undo, redo: redo)
    }

    /// For a change made outside the register, such as renaming an account, so Command-Z covers it in order.
    func canUndo(_ step: LedgerStep) {
        isSteppingBack = false
        registerUndo(step.name, step.redo, undo: step.undo)
    }

    private func registerUndo(_ name: String, _ change: @escaping Change, undo: @escaping Change, redo: Change? = nil) {
        undoManager?.registerUndo(withTarget: self) { editor in
            MainActor.assumeIsolated {
                // The open row may show what is about to change.
                if case .row = editor.target { editor.cancel() }
                do {
                    try editor.apply(name, undo, undo: redo ?? change)
                } catch {
                    editor.report(Self.message(error))
                    editor.putBack(name, change, undo: undo, redo: redo)
                }
            }
        }
        undoManager?.setActionName(name)
    }

    /// After an undo or redo that couldn't be saved. The step has left its list by now, so this
    /// steps back over it without touching the ledger, and it can be tried again.
    private func putBack(_ name: String, _ change: @escaping Change, undo: @escaping Change, redo: Change?) {
        guard let undoManager else { return }
        let wasUndoing = undoManager.isUndoing
        undoManager.registerUndo(withTarget: self) { editor in
            MainActor.assumeIsolated { editor.registerUndo(name, change, undo: undo, redo: redo) }
        }
        undoManager.setActionName(name)
        // One step can hold several changes. Stepping back once covers them all.
        guard !isSteppingBack else { return }
        isSteppingBack = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isSteppingBack else { return }
            self.isSteppingBack = false
            if wasUndoing { self.undoManager?.redo() } else { self.undoManager?.undo() }
        }
    }

    /// Only messages known to hold no details.
    static func message(_ error: any Error) -> String {
        (error as? LedgerError)?.message ?? (error as? any DetailFreeError)?.message ?? "The change couldn't be saved. Nothing was changed."
    }

    // MARK: Typing

    func text(at place: EntryPlace) -> String {
        guard let draft else { return "" }
        switch place {
        case .date: return draft.date
        case .account: return draft.accountText
        case .payee: return draft.payee
        case .category: return draft.choiceText
        case .transferCategory: return draft.transferText
        case .memo: return draft.memo
        case .outflow: return draft.amount.outflow
        case .inflow: return draft.amount.inflow
        case .signed: return draft.amount.signed
        case .part(let id, let part):
            guard let line = draft.parts.first(where: { $0.id == id }) else { return "" }
            switch part {
            case .category: return line.text
            case .outflow: return line.amount.outflow
            case .inflow: return line.amount.inflow
            case .signed: return line.amount.signed
            }
        }
    }

    /// What was imported, to show under a box whose saved value is different.
    func importedText(at place: EntryPlace) -> String? {
        guard let imported, let saved = start?.original else { return nil }
        let isSameAmount = saved.lines.contains { $0.account == imported.account && $0.amount == imported.amount }
        switch place {
        case .date: return imported.date == saved.date ? nil : dates().text(imported.date)
        case .payee: return imported.payee == saved.payee || imported.payee.isEmpty ? nil : imported.payee
        case .signed: return isSameAmount ? nil : imported.amount.dollars
        case .outflow: return isSameAmount || imported.amount >= .zero ? nil : imported.amount.size
        case .inflow: return isSameAmount || imported.amount < .zero ? nil : imported.amount.size
        default: return nil
        }
    }

    func type(_ text: String, at place: EntryPlace) {
        guard var draft, self.text(at: place) != text else { return }
        switch place {
        case .date: draft.date = text
        case .account: (draft.accountText, draft.account) = (text, nil)
        case .payee: draft.payee = text
        case .category: (draft.choiceText, draft.choice) = (text, nil)
        case .transferCategory: (draft.transferText, draft.transferCategory) = (text, nil)
        case .memo: draft.memo = text
        case .outflow: draft.amount.outflow = text
        case .inflow: draft.amount.inflow = text
        case .signed: draft.amount.signed = text
        case .part(let id, let part):
            guard let index = draft.parts.firstIndex(where: { $0.id == id }) else { return }
            switch part {
            case .category: (draft.parts[index].text, draft.parts[index].category) = (text, nil)
            case .outflow: draft.parts[index].amount.outflow = text
            case .inflow: draft.parts[index].amount.inflow = text
            case .signed: draft.parts[index].amount.signed = text
            }
        }
        self.draft = draft
        problem = nil
        refreshSuggestions(at: place)
    }

    func ready(_ place: EntryPlace, _ takeCursor: @escaping @MainActor (String) -> Bool) { boxes[place] = takeCursor }

    func listReady(_ takeKeys: @escaping @MainActor () -> Void) { listTakesKeys = takeKeys }

    /// The person clicked into a box.
    func focused(_ place: EntryPlace) {
        guard draft != nil, focus.place != place else { return }
        focus.place = place
        refreshSuggestions(at: place)
    }

    private func move(to place: EntryPlace?) {
        focus = Focus(place: place, request: focus.request + 1)
        // At once if the box is on screen. Otherwise it takes the cursor when it appears.
        if let place { _ = boxes[place]?(text(at: place)) }
        if let place { refreshSuggestions(at: place) } else {
            suggest([])
            listTakesKeys()
        }
    }

    func command(_ command: Command, at place: EntryPlace) -> Bool {
        guard draft != nil else { return false }
        switch command {
        case .next:
            if let highlighted { choose(suggestions[highlighted], at: place) } else { advance(from: place) }
        case .submit:
            if let highlighted { choose(suggestions[highlighted], at: place) } else { commit() }
        case .previous:
            let places = places
            if let index = places.firstIndex(of: place), index > 0 { move(to: places[index - 1]) }
        case .up: highlight((highlighted ?? 0) - 1)
        case .down:
            if suggestions.isEmpty { refreshSuggestions(at: place, isAsked: true) }
            highlight((highlighted ?? -1) + 1)
        case .cancel: cancel()
        case .delete: return false
        }
        return true
    }

    /// With the Memo column hidden, only a transaction that has a memo gets a box for it.
    var skipsMemo: Bool { hidden(showsAccount).contains(.memo) && start?.memo.isEmpty != false && draft?.memo.isEmpty != false }

    private var places: [EntryPlace] { draft?.places(columns(), showsAccount: showsAccount, skipsMemo: skipsMemo, in: ledger()) ?? [] }

    private func advance(from place: EntryPlace) {
        let places = places
        guard let index = places.firstIndex(of: place) else { return }
        if index + 1 < places.count { return move(to: places[index + 1]) }
        // The last box. A split that isn't finished gets another line.
        if let left = draft?.unassigned(columns()), left != .zero, draft?.parts.last?.category != nil {
            let part = TransactionDraft.Part()
            draft?.parts.append(part)
            return move(to: .part(part.id, .category))
        }
        commit()
    }

    // MARK: Suggestions

    private func highlight(_ index: Int) {
        guard !suggestions.isEmpty else { return }
        highlighted = min(max(index, 0), suggestions.count - 1)
    }

    private func suggest(_ new: [Suggestion], highlighting index: Int? = nil) {
        suggestions = new
        highlighted = new.isEmpty ? nil : index
    }

    /// A box that is already filled in stays quiet unless the down arrow asks.
    private func refreshSuggestions(at place: EntryPlace, isAsked: Bool = false) {
        guard let draft else { return suggest([]) }
        let ledger = ledger(), typed = text(at: place).trimmingCharacters(in: .whitespaces)

        func categories() -> [Suggestion] {
            ledger.categoryTree().filter { !$0.category.isArchived }
                .map { Suggestion(value: .choice(.category($0.id)), name: $0.label, category: $0) }
        }
        func accounts(besides other: RecordID<Account>?) -> [Account] {
            ledger.accounts.values.filter { !$0.isArchived && $0.id != other }.sorted { ($0.name.lowercased(), $0.name) < ($1.name.lowercased(), $1.name) }
        }
        let new = Suggestion(value: .newCategory, name: "+ New Category")
        // Something is always marked once you type, so Tab takes the best match. A finished choice needs nothing.
        func offer(_ all: [Suggestion], isChosen: Bool, last: [Suggestion] = []) {
            if isChosen && !isAsked { return suggest([]) }
            suggest((isChosen ? all : Self.best(all, for: typed)) + last, highlighting: isChosen || typed.isEmpty ? nil : 0)
        }

        switch place {
        case .payee:
            // Never marked for you, because a new payee is as likely as an old one.
            let matches = typed.isEmpty ? [] : Self.best(payees.map { Suggestion(value: .payee($0), name: $0) }, for: typed)
            suggest(Array(matches.filter { $0.name != typed }.prefix(8)))
        case .account:
            offer(accounts(besides: nil).map { Suggestion(value: .account($0.id), name: $0.name) }, isChosen: draft.account != nil)
        case .category:
            let transfers = accounts(besides: draft.account).map { account in
                let choice = TransactionDraft.Choice.transfer(account.id)
                return Suggestion(value: .choice(choice), name: TransactionDraft.name(of: choice, in: ledger))
            }
            offer(categories() + transfers + [Suggestion(value: .choice(.split), name: "Split")], isChosen: draft.choice != nil, last: [new])
        case .transferCategory:
            offer(categories(), isChosen: draft.transferCategory != nil, last: [new])
        case .part(let id, .category):
            offer(categories(), isChosen: draft.parts.first { $0.id == id }?.category != nil, last: [new])
        default:
            suggest([])
        }
    }

    /// Names that start with the text come first, then ones with a word that does, then the rest that contain it.
    /// Last are categories whose place has every word, so "food" also finds what is inside Food.
    static func best(_ all: [Suggestion], for typed: String) -> [Suggestion] {
        guard !typed.isEmpty else { return all }
        func rank(_ name: String) -> Int? {
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            guard let range = name.range(of: typed, options: options) else { return nil }
            if range.lowerBound == name.startIndex { return 0 }
            return name.split(separator: " ").contains { $0.range(of: typed, options: options)?.lowerBound == $0.startIndex } ? 1 : 2
        }
        func isInside(_ item: Suggestion) -> Bool {
            guard let path = item.category?.path else { return false }
            return typed.split(whereSeparator: \.isWhitespace).allSatisfy { path.localizedStandardContains($0) }
        }
        let ranked = all.compactMap { item in
            (rank(item.category?.category.name ?? item.name) ?? rank(item.spoken) ?? (isInside(item) ? 3 : nil)).map { (item, $0) }
        }
        return (0...3).flatMap { level in ranked.filter { $0.1 == level }.map(\.0) }
    }

    func choose(_ suggestion: Suggestion) {
        if let place = focus.place { choose(suggestion, at: place) }
    }

    private func choose(_ suggestion: Suggestion, at place: EntryPlace) {
        switch suggestion.value {
        case .payee(let name): draft?.payee = name
        case .account(let id): 
            draft?.account = id
            draft?.accountText = suggestion.name
        case .choice(let choice): set(choice, named: suggestion.name, at: place)
        case .newCategory:
            let typed = text(at: place).trimmingCharacters(in: .whitespaces)
            let isChosen = switch place {
            case .category: draft?.choice != nil
            case .transferCategory: draft?.transferCategory != nil
            case .part(let id, _): draft?.parts.first { $0.id == id }?.category != nil
            default: false
            }
            newCategory = NewCategory(place: place, form: CategoryForm(name: isChosen ? "" : typed))
            return suggest([])
        }
        advance(from: place)
    }

    private func set(_ choice: TransactionDraft.Choice, named name: String, at place: EntryPlace) {
        problem = nil
        if case .category(let id) = choice {
            switch place {
            case .transferCategory:
                draft?.transferCategory = id
                draft?.transferText = name
                return
            case .part(let part, _):
                guard let index = draft?.parts.firstIndex(where: { $0.id == part }) else { return }
                draft?.parts[index].category = id
                draft?.parts[index].text = name
                return
            default: break
            }
        }
        draft?.choice = choice
        draft?.choiceText = name
        if choice == .split, draft?.parts.isEmpty == true { draft?.parts = [.init()] }
    }

    // MARK: New category

    func addCategory() {
        guard var new = newCategory else { return }
        var added: BudgetCategory?
        // Not part of undo, because categories are never deleted.
        do { try save { added = try new.form.add(to: &$0) } } catch {
            new.form.problem = Self.message(error)
            newCategory = new
            return
        }
        newCategory = nil
        guard let added else { return }
        set(.category(added.id), named: ledger().label(of: added.id), at: new.place)
        advance(from: new.place)
    }

    func closeNewCategory() {
        guard let place = newCategory?.place else { return }
        newCategory = nil
        move(to: place)
    }

    func removePart(_ id: UUID) {
        draft?.parts.removeAll { $0.id == id }
        move(to: .category)
    }
}

/// An error whose message is always safe to show, because it holds no amounts or names.
protocol DetailFreeError: Error {
    var message: String { get }
}

extension String {
    /// For VoiceOver and searching, which need the word.
    var spellingOutTransfers: String { replacingOccurrences(of: RegisterRow.transferMark, with: "Transfer:") }
}
