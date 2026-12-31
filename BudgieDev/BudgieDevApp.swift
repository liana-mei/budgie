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
    }
}
