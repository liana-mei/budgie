import Combine
import SwiftUI

/// Which set of made-up rows is showing.
@MainActor
final class FakeDataModel: ObservableObject {
    @Published private(set) var seed: UInt64 = 1
    @Published private(set) var rows = FakeDataGenerator(seed: 1).year()

    func show(_ seed: UInt64) {
        self.seed = seed
        rows = FakeDataGenerator(seed: seed).year()
    }
}

/// A plain look at the generator's output. The themed register replaces it in step 1.4.
struct FakeDataView: View {
    @StateObject private var model = FakeDataModel()

    var body: some View {
        Table(model.rows) {
            TableColumn("Date", value: \.date)
            TableColumn("Account", value: \.account)
            TableColumn("Payee", value: \.payee)
            TableColumn("Category") { Text($0.category ?? "Transfer") }
            TableColumn("Amount") { row in
                Text(Self.dollars(row.cents))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .safeAreaInset(edge: .top) {
            Label("Fake data only. Never put real data in this app.", systemImage: "testtube.2")
                .frame(maxWidth: .infinity)
                .padding()
                .background(.bar)
        }
        .toolbar {
            Text("Set \(model.seed), \(model.rows.count) rows")
                .padding(.horizontal)
            Button("Previous Set", systemImage: "chevron.left") { model.show(model.seed - 1) }
                .disabled(model.seed == 1)
            Button("Next Set", systemImage: "chevron.right") { model.show(model.seed + 1) }
        }
        .frame(minWidth: 720, minHeight: 420)
    }

    /// Works on whole cents, so nothing is ever rounded.
    static func dollars(_ cents: Int) -> String {
        let size = cents.magnitude
        let fraction = size % 100
        return "\(cents < 0 ? "−" : "")$\((size / 100).formatted(.number.locale(Locale(identifier: "en_US")))).\(fraction < 10 ? "0" : "")\(fraction)"
    }
}
