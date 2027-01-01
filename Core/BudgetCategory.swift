import Foundation

public struct BudgetCategory: Identifiable, Hashable, Sendable, Redacted {
    public enum Kind: Sendable {
        case spending, income
        /// Built in: what an account held when you started. Never counted as income.
        case openingBalance
        /// Built in: gains and losses in tracking accounts.
        case marketChange
        /// Built in: imported and not categorized yet.
        case uncategorized
    }

    public let id: RecordID<BudgetCategory>
    public var name: String
    public let kind: Kind
    public internal(set) var isArchived: Bool
    /// The category it is inside, or nil at the top.
    public internal(set) var parent: RecordID<BudgetCategory>?
    /// Where it comes among the others in the same place.
    public internal(set) var position: Int
    /// Nil uses the color of the category it is inside. `blank` shows none.
    public internal(set) var color: CategoryColor?

    public init(id: RecordID<BudgetCategory> = .init(), name: String, isIncome: Bool = false,
                isArchived: Bool = false, parent: RecordID<BudgetCategory>? = nil, position: Int = 0, color: CategoryColor? = nil) {
        self.init(id: id, name: name, kind: isIncome ? .income : .spending, isArchived: isArchived)
        self.parent = parent
        self.position = position
        self.color = color
    }

    private init(id: RecordID<BudgetCategory>, name: String, kind: Kind, isArchived: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isArchived = isArchived
        position = 0
    }

    public var isBuiltIn: Bool { kind != .spending && kind != .income }

    // The IDs are the same on every device, so syncing never makes a second copy. Never change them.
    public static let openingBalance = BudgetCategory(
        id: .init(UUID(uuid: (0xB0, 0xD6, 0x1E, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))),
        name: "Opening balance", kind: .openingBalance)
    public static let marketChange = BudgetCategory(
        id: .init(UUID(uuid: (0xB0, 0xD6, 0x1E, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 2))),
        name: "Market change", kind: .marketChange)
    public static let uncategorized = BudgetCategory(
        id: .init(UUID(uuid: (0xB0, 0xD6, 0x1E, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 3))),
        name: "Uncategorized", kind: .uncategorized)
}
