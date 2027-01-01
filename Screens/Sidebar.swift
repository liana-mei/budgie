import BudgieCore
import SwiftUI

/// What the main area shows.
enum Screen: Hashable {
    case allTransactions
    case account(RecordID<Account>)
    case settings(SettingsTab)

    var isInSettings: Bool {
        if case .settings = self { true } else { false }
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case display = "Display", categories = "Categories", saves = "Saves"

    var id: Self { self }
}

struct Sidebar: View {
    @Environment(\.theme) private var theme
    let groups: [AccountGroup]
    let netWorth: Money
    @Binding var screen: Screen
    let addAccount: () -> Void
    let editAccount: (RecordID<Account>) -> Void

    var body: some View {
        List(selection: selection) {
            Label("All Transactions", systemImage: "list.bullet")
                .font(theme.navigation)
                .tag(Screen.allTransactions)
            ForEach(groups) { group in
                // A row, not a section heading, because macOS gives headings a different right edge.
                // The same size as the accounts, so the decimal points line up. Capitals and color set it apart.
                line(group.name, group.total)
                    .textCase(.uppercase)
                    .foregroundStyle(theme.accent)
                    .padding(.top, 12)
                    .selectionDisabled()
                    .accessibilityAddTraits(.isHeader)
                ForEach(group.rows) { row in
                    line(row.name, row.balance)
                        .tag(Screen.account(row.id))
                        .contextMenu { Button("Edit Account…") { editAccount(row.id) } }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Divider()
                line("Net worth", netWorth)
                link("Add Account", "plus.circle", action: addAccount)
                    .foregroundStyle(theme.quiet)
                settingsLink
            }
            .padding([.horizontal, .bottom])
        }
        .background(theme.sidebar)
        .navigationSplitViewColumnWidth(min: theme.scaled(250), ideal: theme.scaled(280))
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
        link("Settings", "gearshape") { if !screen.isInSettings { screen = .settings(.display) } }
            .foregroundStyle(screen.isInSettings ? theme.accent : theme.quiet)
            .accessibilityAddTraits(screen.isInSettings ? .isSelected : [])
    }

    private func link(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: symbol)
                .font(theme.navigation)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
