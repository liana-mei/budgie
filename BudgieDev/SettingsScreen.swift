import BudgieStorage
import SwiftUI

/// Display choices, plus backups, export and restore, kept out of the way of everyday use.
struct SettingsScreen: View {
    @Environment(\.theme) private var theme
    @AppStorage(AmountColumns.settingName) private var columns = AmountColumns.outAndIn
    @ObservedObject var model: FakeLedgerModel

    var body: some View {
        Form {
            Section("Display") {
                Picker("Amounts", selection: $columns) {
                    ForEach(AmountColumns.allCases) { Text($0.name) }
                }
            }

            Section {
                LabeledContent("Save an encrypted copy") {
                    Button("Export…") { model.chooseWhereToExport() }
                }
                LabeledContent("Bring back an encrypted copy") {
                    Button("Restore from Export…") { model.chooseExportToRestore() }
                }
            } header: {
                Text("Encrypted Export")
            } footer: {
                Text("One file, locked with a passphrase. Keep it somewhere other than this Mac.")
            }

            Section {
                if model.backups.isEmpty {
                    Text("No backups yet").foregroundStyle(theme.quiet)
                }
                ForEach(model.backups) { backup in
                    LabeledContent {
                        Button("Restore…") { model.backupToRestore = backup }
                            .accessibilityLabel("Restore backup from \(backup.when)")
                    } label: {
                        Text(backup.when)
                        Text(backup.backup.reason)
                    }
                }
            } header: {
                Text("Backups")
            } footer: {
                Text("Every change is saved as you make it. A backup is made each day and kept on this Mac, so it won't help if you lose the Mac.")
            }
        }
        .formStyle(.grouped)
        .font(theme.body)
        .navigationTitle("Settings")
    }
}
