import BudgieCore
import Foundation

/// A new category, before it is added.
struct CategoryForm: Equatable, Redacted {
    struct Problem: DetailFreeError, Equatable {
        let message: String
    }

    var name = ""
    /// Nothing can be inside a category of the other kind, so changing this empties the place.
    var isIncome = false {
        didSet { if isIncome != oldValue { parent = nil } }
    }
    var parent: RecordID<BudgetCategory>?
    var color: CategoryColor?
    var problem: String?

    func add(to ledger: inout Ledger) throws -> BudgetCategory {
        let last = ledger.siblings(under: parent, isIncome: isIncome).last
        let category = BudgetCategory(name: try Self.checked(name, under: parent, in: ledger), isIncome: isIncome, parent: parent,
                                      position: (last?.position ?? -1) + 1, color: color)
        try ledger.add(category)
        return category
    }

    /// Two categories can share a name only in different places.
    static func checked(_ name: String, under parent: RecordID<BudgetCategory>?, besides id: RecordID<BudgetCategory>? = nil,
                        in ledger: Ledger) throws(Problem) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Problem(message: "Give it a name.") }
        let same = ledger.categories.values.first {
            $0.id != id && $0.parent == parent && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        if let same { throw Problem(message: same.isArchived ? "An archived category there has that name." : "There's already a category there with that name.") }
        return name
    }

    /// Where a category can go: every one in use of the same kind, except itself and what is inside it.
    static func places(isIncome: Bool, for id: RecordID<BudgetCategory>? = nil, in ledger: Ledger) -> [CategoryPlace] {
        let left = Set(id.map { [$0] + ledger.descendants(of: $0).map(\.id) } ?? [])
        return ledger.categoryTree().filter { ($0.category.kind == .income) == isIncome && !$0.category.isArchived && !left.contains($0.id) }
    }

    static func typeName(_ category: BudgetCategory) -> String { category.kind == .income ? "Income" : "Spending" }
}
