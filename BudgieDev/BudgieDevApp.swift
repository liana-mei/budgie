import SwiftUI

/// The development app. It only ever holds made-up data.
@main
struct BudgieDevApp: App {
    private let storage = Startup.storage(for: .budgieDev)

    var body: some Scene {
        Window("Budgie Dev", id: "main") {
            FakeDataView()
        }
    }
}
