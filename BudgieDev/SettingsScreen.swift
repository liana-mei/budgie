import BudgieCore
import BudgieStorage
import SwiftUI

/// Everything kept out of the way of everyday use, in tabs.
struct SettingsScreen: View {
    @Environment(\.theme) private var theme
    @ObservedObject var model: LedgerModel
    let tab: SettingsTab
    let ledgerUndo: UndoManager?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(theme.title).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                .padding([.horizontal, .top])
            HStack(spacing: 24) {
                ForEach(SettingsTab.allCases) { button($0) }
            }
            .padding(.horizontal)
            .padding(.top, 12)
            Divider()
            switch tab {
            case .display: DisplaySettings()
            case .categories: CategoriesScreen(editor: model.categoryEditor, ledger: model.ledger, ledgerUndo: ledgerUndo)
            case .saves: SavesSettings(model: model)
            }
        }
        .background(theme.page)
        .navigationTitle("Settings")
        .toolbar(removing: .title)
    }

    private func button(_ choice: SettingsTab) -> some View {
        Button { model.go(to: .settings(choice)) } label: {
            Text(choice.rawValue)
                .font(theme.body)
                .foregroundStyle(choice == tab ? theme.accent : theme.quiet)
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { if choice == tab { Rectangle().fill(theme.accent).frame(height: 2) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(choice == tab ? .isSelected : [])
    }
}

private struct DisplaySettings: View {
    @Environment(\.theme) private var theme
    @AppStorage(ThemeMode.settingName) private var mode = ThemeMode.match
    @AppStorage(TextSize.settingName) private var size = TextSize.standard
    @AppStorage(AmountColumns.settingName) private var columns = AmountColumns.outAndIn
    @AppStorage(CategoryLook.settingName) private var look = CategoryLook.badges
    @AppStorage(DateStyle.settingName) private var dates = DateStyle()
    @AppStorage(CategoryPalette.settingName) private var palette = CategoryPalette()
    @AppStorage(ClockTime.settingName) private var uses24Hours = ClockTime.macUses24Hours
    @StateObject private var editor = ThemeEditor()
    @StateObject private var typing = DateStyleTyping()
    @StateObject private var typingColors = CategoryPaletteTyping()

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            form.frame(minWidth: 340, maxWidth: theme.scaled(410))
            ThemePreview(editor: editor)
                .frame(minWidth: 260, maxWidth: .infinity, maxHeight: theme.scaled(560))
                .padding([.vertical, .trailing], 20)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var form: some View {
        Form {
            Section {
                ThemeControls(editor: editor)
            }
            Section {
                LabeledContent("Mode") {
                    ThemedPicker(name: "Mode", groups: [.init(options: ThemeMode.allCases.map { ($0.name, $0) })], selection: $mode)
                }
                LabeledContent("Text size") {
                    ThemedPicker(name: "Text size", groups: [.init(options: TextSize.allCases.map { ($0.name, $0) })], selection: $size)
                }
                LabeledContent("Categories") {
                    ThemedPicker(name: "Categories", groups: [.init(options: CategoryLook.allCases.map { ($0.name, $0) })], selection: $look)
                }
                CategoryPaletteRow(typing: typingColors, palette: $palette)
            } header: {
                Text("Look")
            }
            Section {
                LabeledContent("Amounts") {
                    ThemedPicker(name: "Amounts", groups: [.init(options: AmountColumns.allCases.map { ($0.name, $0) })], selection: $columns)
                }
                DateStyleRow(typing: typing, dates: $dates, today: .today())
                Toggle("24-hour time", isOn: $uses24Hours).toggleStyle(.switch)
            } header: {
                Text("Format")
            }
        }
        .themedForm()
    }
}

/// Backups, export and restore.
private struct SavesSettings: View {
    @Environment(\.theme) private var theme
    @ObservedObject var model: LedgerModel

    var body: some View {
        Form {
            Section {
                LabeledContent("Save an encrypted copy") {
                    TextButton("Export…") { model.chooseWhereToExport() }
                }
                LabeledContent("Restore an encrypted copy") {
                    TextButton("Restore from Export…") { model.chooseExportToRestore() }
                }
            } header: {
                Text("Encrypted Export")
            } footer: {
                Text("One file, locked with a passphrase. Keep it somewhere other than this Mac.")
            }

            Section {
                LabeledContent("Made-up files to try importing") {
                    TextButton("Save Files…") { saveFakeBankFiles() }
                }
            } header: {
                Text("Fake Bank Files")
            }

            Section {
                LabeledContent("Replace everything with new made-up data") {
                    TextButton("Start Over…") { model.isStartingOver = true }
                        .confirmationDialog("Replace everything in the fake ledger?", isPresented: $model.isStartingOver) {
                            Button("Start Over") { model.startOver() }
                        } message: {
                            Text("Anything you added or changed goes too. The current data is backed up first.")
                        }
                }
            } header: {
                Text("Fake Ledger")
            }

            Section {
                LabeledContent("Start again from this month") {
                    TextButton("Reset Budget…") { model.isResettingBudget = true }
                        .confirmationDialog("Reset the budget?", isPresented: $model.isResettingBudget) {
                            Button("Reset Budget") { model.resetBudget() }
                        } message: {
                            Text("Every assigned amount is cleared, and so is anything left over or overspent from earlier months. "
                                + "Transactions keep their categories.")
                        }
                }
            } header: {
                Text("Budget")
            }

            Section {
                LabeledContent(model.hasRecoveryCode ? "Saved" : "Not saved yet") {
                    TextButton("New Code…") { model.newRecoveryCode() }
                }
            } header: {
                Text("Recovery Code")
            } footer: {
                Text("Opens your ledger and backups if this Mac can't unlock them, such as on a new Mac.")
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
        .themedForm()
    }

    private func saveFakeBankFiles() {
        let panel = NSOpenPanel()
        panel.message = "Choose a folder for the made-up bank files."
        panel.prompt = "Save Here"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            let files = FakeBankFiles.all(in: FakeBankFiles.recent(.today()))
            for file in files { try Data(file.text.utf8).write(to: folder.appending(path: file.name), options: .withoutOverwriting) }
            model.notice = "Saved \(files.count) made-up bank files."
        } catch { model.notice = "The files couldn't all be saved. Some may already be in that folder." }
    }
}
