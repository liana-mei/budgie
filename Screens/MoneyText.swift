import BudgieCore
import SwiftUI

extension Money {
    /// Such as "−$1,234.56". Works on whole cents, so nothing is ever rounded.
    var dollars: String { (cents < 0 ? "−" : "") + size }

    /// The same without a sign, for the Outflow and Inflow columns.
    var size: String {
        let size = cents.magnitude, fraction = size % 100
        let whole = (size / 100).formatted(.number.locale(Locale(identifier: "en_US")))
        return "$\(whole).\(fraction < 10 ? "0" : "")\(fraction)"
    }
}

/// A balance in the ledger font.
struct BalanceText: View {
    @Environment(\.theme) private var theme
    let money: Money
    var isTotal = false

    var body: some View {
        Text(money.dollars)
            .font(isTotal ? theme.ledgerTotal : theme.ledger)
            .foregroundStyle(theme.balance(money < .zero))
            .lineLimit(1)
    }
}
