import BudgieCore
import SwiftUI

/// What the main area shows.
enum Screen: Hashable {
    case allTransactions
    case account(RecordID<Account>)
    case settings
}

struct Sidebar: View {
    @Environment(\.theme) private var theme
    let groups: [AccountGroup]
    let netWorth: Money
    @Binding var screen: Screen

    var body: some View {
        List(selection: selection) {
            Label("All Transactions", systemImage: "list.bullet")
                .font(theme.navigation)
                .tag(Screen.allTransactions)
            ForEach(groups) { group in
                Section {
                    ForEach(group.rows) { row in
                        line(row.name, row.balance)
                            .tag(Screen.account(row.id))
                    }
                } header: {
                    HStack {
                        Text(group.name)
                        Spacer()
                        Text(group.total.dollars)
                    }
                    .font(theme.navigationHeading)
                    .foregroundStyle(theme.quiet)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Divider()
                line("Net worth", netWorth)
                settingsLink
            }
            .padding([.horizontal, .bottom])
        }
        .navigationSplitViewColumnWidth(min: 250, ideal: 280)
    }

    /// The list can clear its selection, but some screen is always showing.
    private var selection: Binding<Screen?> {
        Binding { screen } set: { if let new = $0 { screen = new } }
    }

    private func line(_ name: String, _ balance: Money) -> some View {
        HStack {
            Text(name).font(theme.navigation).lineLimit(1)
            Spacer()
            // Left in the list's own color, so it stays readable when the row is selected.
            Text(balance.dollars).font(theme.ledger).lineLimit(1).layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }

    /// Kept apart from everyday things.
    private var settingsLink: some View {
        Button { screen = .settings } label: {
            Label("Settings", systemImage: "gearshape")
                .font(theme.navigation)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(screen == .settings ? theme.accent : theme.quiet)
        .accessibilityAddTraits(screen == .settings ? .isSelected : [])
    }
}
