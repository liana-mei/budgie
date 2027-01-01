import BudgieCore
import BudgieStorage
import SwiftUI

/// The shared screens, filled from the saved fake ledger.
struct FakeLedgerView: View {
    @Environment(\.theme) private var theme
    @Environment(\.undoManager) private var undoManager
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
                        TextButton("Restore from Export…") { model.chooseExportToRestore() }
                    }
                }
            } else {
                ledger
            }
        }
        .frame(minWidth: 1100, minHeight: 460)
        .tint(theme.accent)
        .sheet(item: $model.askingPassphrase) { PassphraseSheet(model: model, isExport: $0.isExport) }
        .sheet(item: $model.accountForm) { form in
            // The sheet's own copy fills in while it closes.
            AccountSheet(form: Binding { model.accountForm ?? form } set: { if model.accountForm != nil { model.accountForm = $0 } },
                         save: model.saveAccount, cancel: { model.accountForm = nil })
        }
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
            Sidebar(groups: model.groups, netWorth: model.netWorth, screen: Binding { model.screen } set: { model.go(to: $0) },
                    addAccount: model.addAccount, editAccount: model.editAccount)
        } detail: {
            Group {
                if model.screen == .settings {
                    SettingsScreen(model: model)
                } else if model.screen == .categories {
                    CategoriesScreen(editor: model.categoryEditor, ledger: model.ledger, ledgerUndo: undoManager) { model.go(to: .settings) }
                        .onAppear { model.editor.undoManager = undoManager }
                } else {
                    RegisterScreen(editor: model.editor, title: model.account?.name ?? "All Transactions", balance: model.account?.balance,
                                   rows: model.rows, ledger: model.ledger, search: $model.search)
                        .toolbar {
                            if case .account(let id) = model.screen {
                                if model.canUpdateBalance(id) {
                                    Button("Update Balance", systemImage: "arrow.triangle.2.circlepath") { model.updateBalance(id) }
                                }
                                Button("Edit Account", systemImage: "pencil") { model.editAccount(id) }
                            }
                            Button("New Transaction", systemImage: "plus") { model.newTransaction() }
                        }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Label("Fake data only. Never put real data in this app.", systemImage: "testtube.2")
                    .font(theme.body)
                    .foregroundStyle(theme.quiet)
                    .frame(maxWidth: .infinity)
                    .padding(8)
                    .background(theme.banner)
            }
        }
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
            ToolbarItem(placement: .cancellationAction) { TextButton("Cancel") { model.stopAsking() } }
            ToolbarItem(placement: .confirmationAction) {
                TextButton(isExport ? "Export" : "Restore") { model.passphraseEntered() }.disabled(!canContinue)
            }
        }
    }
}
