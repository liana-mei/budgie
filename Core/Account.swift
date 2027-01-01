public struct Account: Identifiable, Hashable, Sendable, Redacted {
    public enum Group: Sendable {
        case cash, credit, tracking
    }

    /// The names are saved in the database, so never change them.
    public enum Kind: String, CaseIterable, Sendable {
        case checking, savings, cash
        case creditCard
        case retirement, brokerage, loan, property

        public var group: Group {
            switch self {
            case .checking, .savings, .cash: .cash
            case .creditCard: .credit
            case .retirement, .brokerage, .loan, .property: .tracking
            }
        }
    }

    public let id: RecordID<Account>
    public var name: String
    /// Fixed, because moving an account in or out of the budget would break its old transactions.
    public let kind: Kind
    public internal(set) var isArchived: Bool

    public init(id: RecordID<Account> = .init(), name: String, kind: Kind, isArchived: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isArchived = isArchived
    }

    /// Tracking accounts count toward net worth only.
    public var isInBudget: Bool { kind.group != .tracking }
}
