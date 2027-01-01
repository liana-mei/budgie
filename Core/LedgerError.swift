/// Why the ledger refused a change. The cases carry no details, so they are safe to show or log.
public enum LedgerError: Error, Hashable, CaseIterable, Sendable {
    case unbalanced
    case tooFewLines
    case amountTooLarge
    case repeatedAccount
    case oneAccountPerPurchase
    case categoryNeeded
    case categoryNotAllowed
    case builtInCategory
    case notATrackingAccount
    case unknownAccount
    case unknownCategory
    case unknownTransaction
    case archivedAccount
    case archivedCategory
    case idAlreadyUsed
    case categoryInsideItself
    case mixedCategoryKinds

    public var message: String {
        switch self {
        case .unbalanced: "The lines don't add up to zero."
        case .tooFewLines: "A transaction needs at least two lines."
        case .amountTooLarge: "An amount is too large."
        case .repeatedAccount: "The same account appears twice."
        case .oneAccountPerPurchase: "Use one account per purchase. Enter a second transaction for the other account."
        case .categoryNeeded: "Money moving into or out of the budget needs a category."
        case .categoryNotAllowed: "This transfer can't have a category."
        case .builtInCategory: "That category is reserved for opening balances or market changes."
        case .notATrackingAccount: "Only tracking accounts can have market changes."
        case .unknownAccount: "The account doesn't exist."
        case .unknownCategory: "The category doesn't exist."
        case .unknownTransaction: "The transaction doesn't exist."
        case .archivedAccount: "The account is archived."
        case .archivedCategory: "The category is archived."
        case .idAlreadyUsed: "That record already exists."
        case .categoryInsideItself: "A category can't go inside itself."
        case .mixedCategoryKinds: "Income and spending categories can't go inside each other."
        }
    }
}
