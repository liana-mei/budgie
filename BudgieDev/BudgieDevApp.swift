import SwiftUI

/// The development app. It only ever holds made-up data.
@main
struct BudgieDevApp: App {
    @StateObject private var model = FakeLedgerModel(
        folder: Startup.storage(for: .budgieDev).folder, appID: AppIdentity.budgieDev.appID)

    var body: some Scene {
        Window("Budgie Dev", id: "main") {
            FakeLedgerView(model: model)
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
            }
            // Settings is a screen in the main window, not a window of its own.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.go(to: .settings) }
                    .keyboardShortcut(",")
                    .disabled(model.openingProblem != nil)
            }
        }
    }
}
