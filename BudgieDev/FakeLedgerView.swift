import BudgieCore
import BudgieStorage
import SwiftUI

/// The shared screens, filled from the saved fake ledger.
struct FakeLedgerView: View {
    @Environment(\.theme) private var theme
    @Environment(\.undoManager) private var undoManager
    @ObservedObject var model: LedgerModel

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
                        if problem == .needsRecoveryCode {
                            TextButton("Enter Recovery Code…") { model.ask(.unlock) }
                        } else {
                            backupMenu
                        }
                        TextButton("Restore from Export…") { model.chooseExportToRestore() }
                    }
                }
            } else {
                ledger
            }
        }
        .frame(minWidth: 1124, minHeight: 460)
        .tint(theme.accent)
        .sheet(item: $model.askingPassphrase) { PassphraseSheet(model: model, use: $0) }
        .sheet(isPresented: Binding { model.recoveryCode != nil } set: { if !$0, model.recoveryCode != nil { model.putOffRecoveryCode() } }) {
            if let code = model.recoveryCode {
                RecoveryCodeSheet(code: code.text, replacesOld: model.hasRecoveryCode, keep: model.keepRecoveryCode, cancel: model.putOffRecoveryCode)
            }
        }
        .sheet(item: $model.accountForm) { form in
            // The sheet's own copy fills in while it closes.
            AccountSheet(form: Binding { model.accountForm ?? form } set: { if model.accountForm != nil { model.accountForm = $0 } },
                         save: model.saveAccount, cancel: { model.accountForm = nil })
        }
        .sheet(item: $model.importForm) { form in
            ImportSheet(form: Binding { model.importForm ?? form } set: { if model.importForm != nil { model.importForm = $0 } },
                        ledger: model.ledger, save: model.saveImport, cancel: { model.importForm = nil })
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
        SidebarLayout {
            Sidebar(groups: model.groups, netWorth: model.netWorth, reviewCount: model.reviewCount, screen: Binding { model.screen } set: { model.go(to: $0) },
                    addAccount: model.addAccount, editAccount: model.editAccount)
        } detail: {
            Group {
                if case .settings(let tab) = model.screen {
                    SettingsScreen(model: model, tab: tab, ledgerUndo: undoManager)
                        .onAppear { model.editor.undoManager = undoManager }
                } else if model.screen == .budget {
                    BudgetScreen(editor: model.budgetEditor)
                        .onAppear { model.editor.undoManager = undoManager }
                } else if model.screen == .charts {
                    ChartsScreen(viewer: model.chartViewer)
                        .onAppear { model.editor.undoManager = undoManager }
                } else {
                    RegisterScreen(editor: model.editor, title: model.account?.name ?? "All Transactions", balance: model.account?.balance,
                                   rows: model.rows, longest: model.longestAmounts, ledger: model.ledger, matches: model.matches, arrival: model.arrival,
                                   search: model.search, part: model.chartPart, showEverything: model.showEverything)
                        .toolbar {
                            // Without this, everything sits at the left.
                            ToolbarSpacer(.flexible, placement: .primaryAction)
                            ToolbarItemGroup(placement: .primaryAction) {
                                if case .account(let id) = model.screen {
                                    if model.canUpdateBalance(id) {
                                        Button("Update Balance", systemImage: "arrow.triangle.2.circlepath") { model.updateBalance(id) }
                                    }
                                    Button("Edit Account", systemImage: "pencil") { model.editAccount(id) }
                                }
                                Button("Import Bank File", systemImage: "square.and.arrow.down") { model.chooseBankFile() }
                                Button("New Transaction", systemImage: "plus") { model.newTransaction() }
                            }
                            ToolbarSpacer(.fixed, placement: .primaryAction)
                            ToolbarItem(placement: .primaryAction) {
                                SearchBox(text: $model.search, prompt: "Payee, category or amount", wantsFocus: $model.wantsSearch)
                                    .frame(width: theme.scaled(270))
                            }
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

/// Asks for a passphrase or recovery code. It is used once and never saved.
private struct PassphraseSheet: View {
    @Environment(\.theme) private var theme
    @ObservedObject var model: LedgerModel
    let use: LedgerModel.PassphraseUse

    private var canContinue: Bool {
        switch use {
        case .export: model.passphrase.count >= EncryptedExport.shortestPassphrase && model.passphrase == model.repeated
        case .restore: !model.passphrase.isEmpty
        case .unlock: RecoveryCode(typed: model.passphrase) != nil
        }
    }

    private var action: String {
        switch use {
        case .export: "Export"
        case .restore: "Restore"
        case .unlock: "Unlock"
        }
    }

    var body: some View {
        Form {
            Section {
                if case .unlock = use {
                    // Shown as it is typed, because a long code is easy to get wrong.
                    TextField("Recovery code", text: $model.passphrase).autocorrectionDisabled()
                } else {
                    SecureField("Passphrase", text: $model.passphrase)
                }
                if case .export = use { SecureField("Repeat it", text: $model.repeated) }
            } footer: {
                switch use {
                case .export: Text("Use at least \(EncryptedExport.shortestPassphrase) characters. It isn't saved anywhere. If you forget it, the export can't be opened.")
                case .restore: Text(model.restoreWarning)
                case .unlock: EmptyView()
                }
            }
        }
        .themedForm()
        .frame(width: theme.scaled(420))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { TextButton("Cancel") { model.stopAsking() } }
            ToolbarItem(placement: .confirmationAction) {
                TextButton(action) { model.passphraseEntered() }.disabled(!canContinue)
            }
        }
    }
}
