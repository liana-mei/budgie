import SwiftUI

/// Shares the width out. Dates and money get what they need, and the words share the rest.
struct RegisterColumnWidths: Equatable {
    static let gap: CGFloat = 12
    static let margin: CGFloat = 16

    let date: CGFloat = 92
    let money: CGFloat = 118
    let balance: CGFloat = 126
    let account: CGFloat
    let payee: CGFloat
    let category: CGFloat
    let memo: CGFloat

    init(width: CGFloat, showsAccount: Bool, columns: AmountColumns) {
        let moneyCount: CGFloat = columns == .signed ? 1 : 2
        // An account's own register shows its balance instead of its name.
        let fixed = date + money * moneyCount + (showsAccount ? 0 : balance)
        let count = 5 + moneyCount
        let rest = max(240, width - fixed - Self.gap * (count - 1) - Self.margin * 2)
        let shares: CGFloat = (showsAccount ? 0.9 : 0) + 1.1 + 1.2 + 0.7
        account = showsAccount ? rest * 0.9 / shares : 0
        payee = rest * 1.1 / shares
        category = rest * 1.2 / shares
        memo = rest * 0.7 / shares
    }
}
