import BudgieCore
import SwiftUI

/// How amounts are shown. Kept in the app's own settings, not in the ledger.
enum AmountColumns: String, CaseIterable, Identifiable {
    case outAndIn, signed

    static let settingName = "amountColumns"

    var id: Self { self }
    var name: String {
        switch self {
        case .outAndIn: "Outflow and Inflow"
        case .signed: "One column, plus and minus"
        }
    }
}

/// One account's transactions, or everyone's.
struct RegisterScreen: View {
    @Environment(\.theme) private var theme
    @AppStorage(AmountColumns.settingName) private var columns = AmountColumns.outAndIn

    let title: String
    /// Nil when the list covers every account.
    let balance: Money?
    let rows: [RegisterRow]
    @Binding var search: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(theme.title).foregroundStyle(theme.text).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let balance { BalanceText(money: balance, isTotal: true) }
            }
            .padding()
            table
        }
        .searchable(text: $search, prompt: "Payee, category or amount")
        // Other apps can read a window's title, so it never holds an account name.
        .navigationTitle("Register")
        .toolbar(removing: .title)
    }

    private var table: some View {
        Table(rows) {
            TableColumn("Date") { cell($0.date.text) }
                .width(min: 88, ideal: 88, max: 100)
            if balance == nil {
                TableColumn("Account") { cell($0.account) }
                    .width(min: 80, ideal: 100)
            }
            TableColumn("Payee") { cell($0.payee) }
                .width(min: 100, ideal: 120)
            TableColumn("Category") { cell($0.detail) }
                .width(min: 100, ideal: 130)
            TableColumn("Memo") { cell($0.memo) }
                .width(min: 40, ideal: 50)
            if columns == .outAndIn {
                TableColumn("Outflow") { amount($0.amount < .zero ? $0.amount.size : "", $0.amount) }
                    .width(min: 85, ideal: 90, max: 110)
                    .alignment(.trailing)
                TableColumn("Inflow") { amount($0.amount < .zero ? "" : $0.amount.size, $0.amount) }
                    .width(min: 85, ideal: 90, max: 110)
                    .alignment(.trailing)
            } else {
                TableColumn("Amount") { amount($0.amount.dollars, $0.amount) }
                    .width(min: 90, ideal: 95, max: 120)
                    .alignment(.trailing)
            }
            if balance != nil {
                TableColumn("Balance") { row in
                    if let balance = row.balance { BalanceText(money: balance) }
                }
                .width(min: 95, ideal: 100, max: 125)
                .alignment(.trailing)
            }
        }
        .overlay {
            if rows.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView("No Transactions Yet", systemImage: "list.bullet")
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
    }

    private func cell(_ text: String) -> some View {
        Text(text).font(theme.ledger).foregroundStyle(theme.text).lineLimit(1).help(text)
    }

    private func amount(_ text: String, _ money: Money) -> some View {
        Text(text).font(theme.ledger).foregroundStyle(theme.money(money.cents)).lineLimit(1)
    }
}

extension RegisterRow {
    /// Every word must appear somewhere in the row. Amounts match with or without the dollar sign and commas.
    func matches(_ search: String) -> Bool {
        let places = [date.text, account, payee, memo, detail, amount.size, amount.size.filter { $0 != "," }]
        return search.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            places.contains { $0.localizedStandardContains(String(word)) }
        }
    }
}
