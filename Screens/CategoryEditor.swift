import BudgieCore
import Combine
import Foundation

/// Changing categories in Settings: which one is open, its name while it is typed, and where a dragged one would land.
@MainActor
final class CategoryEditor: ObservableObject {
    typealias ID = RecordID<BudgetCategory>

    enum Spot: Equatable {
        case before(ID), inside(ID), after(ID)

        var target: ID {
            switch self {
            case .before(let id), .inside(let id), .after(let id): id
            }
        }
    }

    @Published private(set) var selected: ID?
    @Published private(set) var name = ""
    @Published private(set) var problem: String?
    @Published private(set) var spot: Spot?
    @Published private(set) var dragged: ID?
    /// Set while asking whether to archive a category that has others inside it.
    @Published var archiving: ID?
    @Published var new: CategoryForm?
    /// A new number puts the cursor in the name box, or the keys back in the list.
    @Published private(set) var nameRequest: Int?
    @Published private(set) var listRequest: Int?

    /// Where the row being dragged is drawn.
    let lifted = LiftedRow()

    private var dragStart: CGPoint?
    private var savedName = ""
    private var requests = 0
    private let ledger: () -> Ledger
    private let save: ((inout Ledger) throws -> Void) throws -> Void
    private let record: (LedgerStep) -> Void

    /// `save` must throw if the change wasn't saved. `record` makes a saved change undoable.
    init(ledger: @escaping () -> Ledger, save: @escaping ((inout Ledger) throws -> Void) throws -> Void, record: @escaping (LedgerStep) -> Void) {
        self.ledger = ledger
        self.save = save
        self.record = record
    }

    var category: BudgetCategory? { selected.flatMap { ledger().categories[$0] } }

    // MARK: Opening one

    /// Saves a half-typed name first. Stays put if that name can't be used.
    func select(_ id: ID?) {
        guard leave() else { return }
        open(id)
        requests += 1
        listRequest = requests
    }

    private func open(_ id: ID?) {
        selected = id
        problem = nil
        savedName = category?.name ?? ""
        name = savedName
    }

    /// Before going somewhere else. Returns false if the name still needs fixing.
    func leave() -> Bool {
        stopDragging()
        guard new == nil else {
            new = nil
            return true
        }
        return saveName()
    }

    /// The ledger changed, perhaps by undo.
    func refresh() {
        guard let category else { return open(nil) }
        if category.name != savedName { open(selected) }
    }

    func reset() {
        new = nil
        stopDragging()
        archiving = nil
        open(nil)
    }

    // MARK: Changing it

    func type(_ text: String) {
        name = text
        problem = nil
    }

    func cancelTyping() {
        open(selected)
        requests += 1
        listRequest = requests
    }

    @discardableResult
    func saveName() -> Bool {
        guard let category, name != savedName else { return true }
        return change("Rename Category") {
            try $0.rename(category.id, to: CategoryForm.checked(self.name, under: category.parent, besides: category.id, in: $0))
        }
    }

    func editName() {
        guard selected != nil else { return }
        requests += 1
        nameRequest = requests
    }

    func setColor(_ color: CategoryColor?) {
        guard let selected, saveName() else { return }
        change("Change Category") { try $0.setColor(color, selected) }
    }

    func setParent(_ parent: ID?) {
        guard let category, category.parent != parent, saveName() else { return }
        change("Move Category") { try Self.move(category.id, under: parent, before: nil, in: &$0) }
    }

    /// Archives at once, or asks first if others would go with it.
    func archive(_ id: ID) {
        guard saveName() else { return }
        if count(inside: id) > 0 { archiving = id } else { setArchived(true, id) }
    }

    func confirmArchive() {
        if let id = archiving { setArchived(true, id) }
        archiving = nil
    }

    func unarchive(_ id: ID) {
        if saveName() { setArchived(false, id) }
    }

    /// How many in use are inside it.
    func count(inside id: ID) -> Int { ledger().descendants(of: id).filter { !$0.isArchived }.count }

    private func setArchived(_ archived: Bool, _ id: ID) {
        change(archived ? "Archive Category" : "Unarchive Category") { try $0.setArchived(archived, id) }
    }

    /// Saves, then remembers how the categories it touched were before.
    @discardableResult
    private func change(_ title: String, _ work: (inout Ledger) throws -> Void) -> Bool {
        let before = ledger().categories
        do { try save(work) } catch {
            problem = RegisterEditor.message(error)
            return false
        }
        problem = nil
        let changed = ledger().categories.values.filter { before[$0.id] != $0 }
        let old = changed.compactMap { before[$0.id] }
        if !changed.isEmpty {
            // A category added since can be archived along with the others. The opposite step puts it back.
            // One list for each direction, so a step whose save fails can be tried again.
            var forUndo: [BudgetCategory] = [], forRedo: [BudgetCategory] = []
            record(LedgerStep(name: title) { forRedo = try $0.restore(old + forUndo) } redo: { forUndo = try $0.restore(changed + forRedo) })
        }
        open(selected)
        return true
    }

    // MARK: Moving

    private func neighbors(of category: BudgetCategory) -> [BudgetCategory] {
        ledger().siblings(under: category.parent, isIncome: category.kind == .income).filter { !$0.isArchived }
    }

    func canMove(_ id: ID, by step: Int) -> Bool {
        guard let category = ledger().categories[id], !category.isArchived else { return false }
        let all = neighbors(of: category)
        return all.firstIndex { $0.id == id }.map { all.indices.contains($0 + step) } ?? false
    }

    /// One place up or down among the ones beside it.
    func move(_ id: ID, by step: Int) {
        guard canMove(id, by: step), let category = ledger().categories[id] else { return }
        let all = neighbors(of: category), index = all.firstIndex { $0.id == id }!
        let next = step < 0 ? index - 1 : index + 2
        guard saveName() else { return }
        change("Move Category") { try $0.move(id, under: category.parent, before: all.indices.contains(next) ? all[next].id : nil) }
    }

    func beginDragging(_ id: ID) { dragged = id }

    /// Keeps the starting point, so the rest of an interrupted drag does nothing.
    func stopDragging() { (spot, dragged) = (nil, nil) }

    /// Below a category that holds others is above the first of them, so the dragged one ends up inside.
    func isFirstInside(_ id: ID) -> Bool {
        spot == .after(id) && ledger().siblings(under: id, isIncome: ledger().categories[id]?.kind == .income).contains { !$0.isArchived && $0.id != dragged }
    }

    /// The pointer moved. A new starting point means a new drag, in case macOS never said the last one ended.
    /// Points count from the top of what is visible, so scrolling doesn't move the starting point.
    func drag(from start: CGPoint, to point: CGPoint, width: Double, in rows: CategoryRows) {
        if start != dragStart {
            stopDragging()
            dragStart = start
            guard let row = rows.inUse(at: start.y - lifted.listTop) else { return }
            lifted.grip = row.height
            beginDragging(row.id)
        }
        // What was picked up is decided once. Otherwise scrolling could put another row under the starting point.
        guard dragged != nil else { return }
        lifted.place = CGPoint(x: point.x - start.x, y: point.y - lifted.grip)
        guard (0...width).contains(point.x), let row = rows.inUse(at: point.y - lifted.listTop) else { return dragLeft() }
        drag(over: row.id, at: row.height, of: rows.rowHeight)
    }

    /// The top and bottom quarters of a row mean beside it. The middle means inside it.
    @discardableResult
    func drag(over id: ID, at height: Double, of rowHeight: Double) -> Bool {
        let new: Spot = height < rowHeight / 4 ? .before(id) : height > rowHeight * 3 / 4 ? .after(id) : .inside(id)
        var trial = ledger()
        let isAllowed = (try? drop(at: new, in: &trial)) != nil
        if spot != (isAllowed ? new : nil) { spot = isAllowed ? new : nil }
        return isAllowed
    }

    /// Over nothing that can take it.
    func dragLeft() { if spot != nil { spot = nil } }

    @discardableResult
    func drop() -> Bool {
        defer {
            stopDragging()
            dragStart = nil
        }
        guard let target = spot, let id = dragged else { return false }
        guard saveName() else { return false }
        open(id)
        return change("Move Category") { try self.drop(id, at: target, in: &$0) }
    }

    private func drop(at spot: Spot, in ledger: inout Ledger) throws {
        guard let dragged else { throw LedgerError.unknownCategory }
        try drop(dragged, at: spot, in: &ledger)
    }

    private func drop(_ id: ID, at spot: Spot, in ledger: inout Ledger) throws {
        func inUse(under parent: ID?, like category: BudgetCategory) -> [ID] {
            ledger.siblings(under: parent, isIncome: category.kind == .income).filter { !$0.isArchived && $0.id != id }.map(\.id)
        }
        // Dropping beside one of the other kind would otherwise only reorder its own list.
        func requireSameKind(_ target: ID) throws {
            if target == id { throw LedgerError.categoryInsideItself }
            if ledger.categories[target]?.kind != ledger.categories[id]?.kind { throw LedgerError.mixedCategoryKinds }
        }
        switch spot {
        case .inside(let target): try Self.move(id, under: target, before: nil, in: &ledger)
        case .before(let target):
            try requireSameKind(target)
            try Self.move(id, under: ledger.categories[target]?.parent, before: target, in: &ledger)
        case .after(let target):
            try requireSameKind(target)
            guard let category = ledger.categories[target] else { throw LedgerError.unknownCategory }
            // Below a category that holds others is above the first of them.
            if let first = inUse(under: target, like: category).first { return try Self.move(id, under: target, before: first, in: &ledger) }
            let beside = inUse(under: category.parent, like: category)
            let next = beside.firstIndex(of: target).map { $0 + 1 } ?? beside.count
            try Self.move(id, under: category.parent, before: beside.indices.contains(next) ? beside[next] : nil, in: &ledger)
        }
    }

    private static func move(_ id: ID, under parent: ID?, before next: ID?, in ledger: inout Ledger) throws {
        guard let category = ledger.categories[id] else { throw LedgerError.unknownCategory }
        if parent != category.parent { _ = try CategoryForm.checked(category.name, under: parent, besides: id, in: ledger) }
        try ledger.move(id, under: parent, before: next)
    }

    // MARK: Adding

    func beginNew() {
        guard leave() else { return }
        // Starts inside the same place as the one that is open.
        let beside = category.flatMap { $0.isArchived ? nil : $0 }
        var form = CategoryForm()
        form.isIncome = beside?.kind == .income
        form.parent = beside?.parent
        new = form
    }

    func addNew() {
        guard var form = new else { return }
        var added: BudgetCategory?
        // Not part of undo, because categories are never deleted.
        do { try save { added = try form.add(to: &$0) } } catch {
            form.problem = RegisterEditor.message(error)
            new = form
            return
        }
        new = nil
        select(added?.id)
    }

    // MARK: Keys

    func listCommand(_ command: RegisterEditor.Command) -> Bool {
        let order = CategoryRows(ledger().categoryTree()).order.map(\.id)
        let index = selected.flatMap { order.firstIndex(of: $0) }
        switch command {
        case .up: select(index.map { order[max(0, $0 - 1)] } ?? order.first)
        case .down: select(index.map { order[min(order.count - 1, $0 + 1)] } ?? order.first)
        case .submit: editName()
        default: return false
        }
        return true
    }
}

/// Follows the pointer. Kept apart from the editor, so moving it doesn't redraw every row.
@MainActor
final class LiftedRow: ObservableObject {
    /// How far sideways it has moved, and how far down it is from the top of what is visible.
    @Published fileprivate(set) var place = CGPoint.zero
    /// Where the whole list starts, from the same top. Less than zero once it is scrolled down.
    var listTop = 0.0
    /// How far down the row it was picked up.
    fileprivate var grip = 0.0
}

/// The list on screen: three groups under headings. Every line has a fixed height, so a point can be matched to its row.
struct CategoryRows {
    let headingHeight: Double
    let rowHeight: Double

    let groups: [(title: String, places: [CategoryPlace])]

    /// `scale` is 1 at the standard text size.
    init(_ places: [CategoryPlace], scale: Double = 1) {
        (headingHeight, rowHeight) = ((44 * scale).rounded(), (28 * scale).rounded())
        let inUse = places.filter { !$0.category.isArchived }
        groups = [("Spending", inUse.filter { $0.category.kind != .income }), ("Income", inUse.filter { $0.category.kind == .income }),
                  ("Archived", places.filter(\.category.isArchived))].filter { !$0.1.isEmpty }
    }

    enum Line: Identifiable {
        enum ID: Hashable { case heading(String), category(RecordID<BudgetCategory>) }

        case heading(String), category(CategoryPlace)

        var id: ID {
            switch self {
            case .heading(let title): .heading(title)
            case .category(let place): .category(place.id)
            }
        }
    }

    var lines: [Line] { groups.flatMap { [.heading($0.title)] + $0.places.map(Line.category) } }
    var order: [CategoryPlace] { groups.flatMap(\.places) }

    /// The category in use at this distance from the top of the list, and how far down its row that is.
    func inUse(at distance: Double) -> (id: RecordID<BudgetCategory>, height: Double)? {
        var top = 0.0
        for group in groups {
            top += headingHeight
            let index = Int(((distance - top) / rowHeight).rounded(.down))
            if group.places.indices.contains(index) {
                return group.places[index].category.isArchived ? nil : (group.places[index].id, distance - top - Double(index) * rowHeight)
            }
            top += Double(group.places.count) * rowHeight
        }
        return nil
    }
}
