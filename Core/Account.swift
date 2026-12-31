public struct Account: Identifiable, Hashable, Sendable, Redacted {
    public enum Group: Sendable {
        case cash, credit, tracking
    }

    public enum Kind: CaseIterable, Sendable {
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
    public internal(set) var isArchived = false

    public init(id: RecordID<Account> = .init(), name: String, kind: Kind) {
        self.id = id
        self.name = name
        self.kind = kind
    }

    /// Tracking accounts count toward net worth only.
    public var isInBudget: Bool { kind.group != .tracking }
}
