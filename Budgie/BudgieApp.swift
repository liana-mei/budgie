import SwiftUI

/// The real app. It has no screens or data yet.
@main
struct BudgieApp: App {
    private let storage = Startup.storage(for: .budgie)

    var body: some Scene {
        Window("Budgie", id: "main") {
            ContentUnavailableView(
                "Nothing here yet",
                systemImage: "book.closed",
                description: Text("Accounts and transactions arrive in a later step. Don't add real data yet."))
                .frame(minWidth: 480, minHeight: 320)
        }
    }
}
