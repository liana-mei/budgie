import Foundation

public struct BudgetCategory: Identifiable, Hashable, Sendable, Redacted {
    public enum Kind: Sendable {
        case spending, income
        /// Built in: what an account held when you started. Never counted as income.
        case openingBalance
        /// Built in: gains and losses in tracking accounts.
        case marketChange
    }

    public let id: RecordID<BudgetCategory>
    public var name: String
    public let kind: Kind
    public internal(set) var isArchived: Bool

    public init(id: RecordID<BudgetCategory> = .init(), name: String, isIncome: Bool = false,
                isArchived: Bool = false) {
        self.init(id: id, name: name, kind: isIncome ? .income : .spending, isArchived: isArchived)
    }

    private init(id: RecordID<BudgetCategory>, name: String, kind: Kind, isArchived: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isArchived = isArchived
    }

    public var isBuiltIn: Bool { kind == .openingBalance || kind == .marketChange }

    // The IDs are the same on every device, so syncing never makes a second copy. Never change them.
    public static let openingBalance = BudgetCategory(
        id: .init(UUID(uuid: (0xB0, 0xD6, 0x1E, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))),
        name: "Opening balance", kind: .openingBalance)
    public static let marketChange = BudgetCategory(
        id: .init(UUID(uuid: (0xB0, 0xD6, 0x1E, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 2))),
        name: "Market change", kind: .marketChange)
}
