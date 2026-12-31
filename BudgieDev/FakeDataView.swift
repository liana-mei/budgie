import BudgieCore
import Combine
import SwiftUI

/// Which made-up ledger is showing, flattened into rows.
@MainActor
final class FakeDataModel: ObservableObject {
    struct AccountRow: Identifiable {
        let id: RecordID<Account>
        let name: String
        let balance: Money
    }

    /// One account's side of one transaction, so a transfer shows as two rows.
    struct Row: Identifiable {
        struct ID: Hashable {
            let transaction: RecordID<LedgerTransaction>
            let account: RecordID<Account>
        }
        let id: ID
        let date: String
        let account: String
        let payee: String
        let category: String
        let amount: Money
    }

    @Published private(set) var seed: UInt64 = 0
    @Published private(set) var accounts: [AccountRow] = []
    @Published private(set) var rows: [Row] = []
    @Published private(set) var netWorth = Money.zero

    init() { show(1) }

    func show(_ seed: UInt64) {
        guard let ledger = try? FakeDataGenerator(seed: seed).year() else {
            fatalError("The fake data broke a ledger rule.")
        }
        self.seed = seed
        let balances = ledger.balances()
        accounts = ledger.accounts.values
            .sorted { $0.name < $1.name }
            .map { AccountRow(id: $0.id, name: $0.name, balance: balances[$0.id] ?? .zero) }
        netWorth = ledger.netWorth()
        rows = ledger.activeTransactions().flatMap { transaction in
            let names = transaction.lines.compactMap { $0.category.flatMap { ledger.categories[$0]?.name } }
            return transaction.lines.compactMap { line in
                line.account.map { account in
                    Row(id: .init(transaction: transaction.id, account: account),
                        date: transaction.date.text,
                        account: ledger.accounts[account]?.name ?? "",
                        payee: transaction.payee,
                        category: names.isEmpty ? "Transfer" : names.joined(separator: ", "),
                        amount: line.amount)
                }
            }
        }
    }
}

/// A plain look at the fake ledger. The themed account list and register replace it in step 1.4.
struct FakeDataView: View {
    @StateObject private var model = FakeDataModel()

    var body: some View {
        NavigationSplitView {
            List {
                Section("Balances") {
                    ForEach(model.accounts) { balance($0.name, $0.balance) }
                }
                Section { balance("Net worth", model.netWorth) }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 240)
        } detail: {
            Table(model.rows) {
                TableColumn("Date", value: \.date)
                TableColumn("Account", value: \.account)
                TableColumn("Payee", value: \.payee)
                TableColumn("Category", value: \.category)
                TableColumn("Amount") { row in
                    amount(row.amount).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .safeAreaInset(edge: .top) {
                Label("Fake data only. Never put real data in this app.", systemImage: "testtube.2")
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(.bar)
            }
        }
        .toolbar {
            Text("Set \(model.seed), \(model.rows.count) rows")
                .padding(.horizontal)
            Button("Previous Set", systemImage: "chevron.left") { model.show(model.seed - 1) }
                .disabled(model.seed == 1)
            Button("Next Set", systemImage: "chevron.right") { model.show(model.seed + 1) }
        }
        .frame(minWidth: 900, minHeight: 420)
    }

    private func balance(_ name: String, _ money: Money) -> some View {
        LabeledContent(name) { amount(money) }
    }

    private func amount(_ money: Money) -> some View {
        Text(Self.dollars(money)).monospacedDigit()
    }

    /// Works on whole cents, so nothing is ever rounded.
    static func dollars(_ money: Money) -> String {
        let size = money.cents.magnitude
        let fraction = size % 100
        return "\(money.cents < 0 ? "−" : "")$\((size / 100).formatted(.number.locale(Locale(identifier: "en_US")))).\(fraction < 10 ? "0" : "")\(fraction)"
    }
}
