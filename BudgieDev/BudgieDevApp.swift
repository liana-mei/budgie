import SwiftUI

/// The development app. It only ever holds made-up data.
@main
struct BudgieDevApp: App {
    @StateObject private var model = LedgerModel(
        folder: Startup.storage(for: .budgieDev).folder, appID: AppIdentity.budgieDev.appID, ledgerName: "Fake Ledger",
        importMessage: "Fake data only. Never choose a file from your bank.",
        startingWith: { try FakeDataGenerator(seed: 1).year(through: .today()) })

    var body: some Scene {
        Window("Budgie Dev", id: "main") {
            FakeLedgerView(model: model).chosenTheme()
        }
        .defaultSize(width: 1280, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Transaction") { model.newTransaction() }
                    .keyboardShortcut("n")
                    .disabled(model.openingProblem != nil || model.isAsking)
                Button("New Account…") { model.addAccount() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(model.openingProblem != nil || model.isAsking)
                Button("Import Bank File…") { model.chooseBankFile() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                    .disabled(model.openingProblem != nil || model.isAsking)
                Button("Clean Up Imported Payees") { model.cleanUpPayees() }
                    .disabled(model.openingProblem != nil || model.isAsking)
            }
            CommandGroup(after: .textEditing) {
                Button("Find") { model.find() }
                    .keyboardShortcut("f")
                    .disabled(model.openingProblem != nil || model.isAsking)
            }
            // Settings is a screen in the main window, not a window of its own.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.openSettings() }
                    .keyboardShortcut(",")
                    .disabled(model.openingProblem != nil)
            }
        }
    }
}
