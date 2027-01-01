import SwiftUI

/// The development app. It only ever holds made-up data.
@main
struct BudgieDevApp: App {
    @StateObject private var model = LedgerModel(
        folder: folder(), appID: AppIdentity.budgieDev.appID, ledgerName: "Fake Ledger",
        startingWith: { try FakeDataGenerator(seed: 1).year() })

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
                Button("Settings…") { model.openSettings() }
                    .keyboardShortcut(",")
                    .disabled(model.openingProblem != nil)
            }
        }
    }

    /// Earlier builds saved made-up data unlocked. It is removed rather than converted, so the app starts again with new made-up data.
    private static func folder() -> URL {
        let folder = Startup.storage(for: .budgieDev).folder, files = FileManager.default
        let ledger = "ledger.sqlite"
        if let names = try? files.contentsOfDirectory(atPath: folder.path), names.contains(ledger) {
            // The ledger goes last, so stopping partway finishes the next time.
            for name in names.filter({ $0 != ledger }) + [ledger] { try? files.removeItem(at: folder.appending(path: name)) }
        }
        return folder
    }
}
