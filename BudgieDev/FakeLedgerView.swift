import BudgieCore
import BudgieStorage
import SwiftUI

/// A plain look at the saved fake ledger. The themed account list and register replace it in step 1.4.
struct FakeLedgerView: View {
    @ObservedObject var model: FakeLedgerModel

    var body: some View {
        Group {
            if let problem = model.openingProblem {
                ContentUnavailableView {
                    Label("Can't Open the Fake Ledger", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text(problem.message)
                } actions: {
                    // Any other problem means the data is fine, so restoring over it would only lose changes.
                    if problem.canRecover {
                        backupMenu
                        Button("Restore from Export…") { model.chooseExportToRestore() }
                    }
                }
            } else {
                ledger
            }
        }
        .frame(minWidth: 900, minHeight: 420)
        .sheet(item: $model.askingPassphrase) { PassphraseSheet(model: model, isExport: $0.isExport) }
        .confirmationDialog("Restore this backup?", isPresented: isPresent($model.backupToRestore), presenting: model.backupToRestore) { backup in
            Button("Restore") { model.restore(.backup(backup.backup)) }
        } message: { backup in
            Text("\(backup.when), \(backup.backup.reason.lowercased()). \(model.restoreWarning)")
        }
        .alert("Budgie Dev", isPresented: isPresent($model.notice), presenting: model.notice) { _ in
            if model.exported != nil {
                Button("Show in Finder") { model.showExport() }
            }
            Button("OK") { model.exported = nil }.keyboardShortcut(.defaultAction)
        } message: { Text($0) }
    }

    private var ledger: some View {
        NavigationSplitView {
            List(selection: selection) {
                Label("All Transactions", systemImage: "list.bullet").tag(FakeLedgerModel.Screen.transactions)
                Section("Balances") {
                    ForEach(model.accounts) { balance($0.name, $0.balance) }
                }
                .selectionDisabled()
                Section { balance("Net worth", model.netWorth) }
                    .selectionDisabled()
            }
            .safeAreaInset(edge: .bottom) { settingsLink }
            .navigationSplitViewColumnWidth(min: 220, ideal: 240)
        } detail: {
            Group {
                switch model.screen {
                case .transactions: transactions
                case .settings: SettingsScreen(model: model)
                }
            }
            .safeAreaInset(edge: .top) {
                Label("Fake data only. Never put real data in this app.", systemImage: "testtube.2")
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(.bar)
            }
        }
    }

    /// The list can clear its selection, but some screen is always showing.
    private var selection: Binding<FakeLedgerModel.Screen?> {
        Binding { model.screen } set: { if let screen = $0 { model.screen = screen } }
    }

    /// Kept apart from everyday things, at the bottom of the sidebar.
    private var settingsLink: some View {
        Button { model.screen = .settings } label: {
            Label("Settings", systemImage: "gearshape")
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(model.screen == .settings ? .primary : .secondary)
        .accessibilityAddTraits(model.screen == .settings ? .isSelected : [])
        .padding()
    }

    private var transactions: some View {
        Table(model.rows) {
            TableColumn("Date", value: \.date)
            TableColumn("Account", value: \.account)
            TableColumn("Payee", value: \.payee)
            TableColumn("Category", value: \.category)
            TableColumn("Amount") { row in
                amount(row.amount).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .toolbar {
            Button("Add Fake Purchase", systemImage: "plus") { model.addPurchase() }
        }
        .navigationTitle("All Transactions")
    }

    /// Only for when the ledger can't be opened. Otherwise backups are in Settings.
    private var backupMenu: some View {
        Menu("Restore a Backup", systemImage: "clock.arrow.circlepath") {
            ForEach(model.backups) { backup in
                Button("\(backup.when) (\(backup.backup.reason.lowercased()))") { model.backupToRestore = backup }
            }
        }
        .disabled(model.backups.isEmpty)
    }

    private func isPresent<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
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

/// Asks for a passphrase. It is used once and never saved.
private struct PassphraseSheet: View {
    @ObservedObject var model: FakeLedgerModel
    let isExport: Bool

    private var canContinue: Bool {
        isExport ? model.passphrase.count >= EncryptedExport.shortestPassphrase && model.passphrase == model.repeated
            : !model.passphrase.isEmpty
    }

    var body: some View {
        Form {
            Section {
                SecureField("Passphrase", text: $model.passphrase)
                if isExport { SecureField("Repeat it", text: $model.repeated) }
            } footer: {
                Text(isExport
                    ? "Use at least \(EncryptedExport.shortestPassphrase) characters. It isn't saved anywhere. If you forget it, the export can't be opened."
                    : model.restoreWarning)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.stopAsking() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(isExport ? "Export" : "Restore") { model.passphraseEntered() }.disabled(!canContinue)
            }
        }
    }
}
