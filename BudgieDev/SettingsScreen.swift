import BudgieCore
import BudgieStorage
import SwiftUI

/// Display choices, plus backups, export and restore, kept out of the way of everyday use.
struct SettingsScreen: View {
    @Environment(\.theme) private var theme
    @AppStorage(AmountColumns.settingName) private var columns = AmountColumns.outAndIn
    @AppStorage(DateStyle.settingName) private var dates = DateStyle()
    @StateObject private var typing = DateStyleTyping()
    @ObservedObject var model: FakeLedgerModel

    var body: some View {
        Form {
            Section("Display") {
                LabeledContent("Amounts") {
                    ThemedPicker(name: "Amounts", groups: [.init(options: AmountColumns.allCases.map { ($0.name, $0) })], selection: $columns)
                }
                DateStyleRow(typing: typing, dates: $dates, today: .today())
            }

            Section("Categories") {
                LabeledContent("Names, order, colors and nesting") {
                    TextButton("Edit Categories…") { model.go(to: .categories) }
                }
            }

            Section {
                LabeledContent("Save an encrypted copy") {
                    TextButton("Export…") { model.chooseWhereToExport() }
                }
                LabeledContent("Bring back an encrypted copy") {
                    TextButton("Restore from Export…") { model.chooseExportToRestore() }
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
                        TextButton("Restore…") { model.backupToRestore = backup }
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
        .onChange(of: dates) { model.datesChanged() }
    }
}
