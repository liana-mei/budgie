import AppKit
import BudgieCore
import SwiftUI

/// What the main area shows.
enum Screen: Hashable {
    case budget
    case allTransactions
    case charts
    case account(RecordID<Account>)
    case settings(SettingsTab)

    var isInSettings: Bool {
        if case .settings = self { true } else { false }
    }

    var isRegister: Bool { self != .budget && self != .charts && !isInSettings }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case display = "Display", categories = "Categories", saves = "Saves"

    var id: Self { self }
}

struct Sidebar: View {
    @Environment(\.theme) private var theme
    let groups: [AccountGroup]
    let netWorth: Money
    /// How many transactions are waiting to be approved.
    let reviewCount: Int
    @Binding var screen: Screen
    let addAccount: () -> Void
    let editAccount: (RecordID<Account>) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Keeps the list out from under the title bar, where the Mac would blur it over the theme's color.
            Rectangle().fill(theme.clear).frame(height: 1)
            list
        }
        .foregroundStyle(theme.text)
        .background(theme.sidebar)
    }

    private var list: some View {
        List(selection: selection) {
            place("Budget", "envelope", .budget)
            place("All Transactions", "list.bullet", .allTransactions, count: reviewCount)
            place("Charts", "chart.bar", .charts)
            Divider().selectionDisabled()
            line("Net worth", netWorth).selectionDisabled()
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
                        .background { highlight(.account(row.id)) }
                        .tag(Screen.account(row.id))
                        .contextMenu { Button("Edit Account…") { editAccount(row.id) } }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Divider()
                link("Add Account", "plus.circle", action: addAccount)
                    .foregroundStyle(theme.quiet)
                settingsLink
            }
            .padding([.horizontal, .bottom])
        }
    }

    private func place(_ name: String, _ symbol: String, _ place: Screen, count: Int = 0) -> some View {
        HStack {
            Label(name, systemImage: symbol)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1)
                    .background { Capsule().fill(theme.banner) }
                    .accessibilityLabel("\(count) to review")
            }
        }
        .font(theme.navigation)
        .accessibilityElement(children: .combine)
        .background { highlight(place) }
        .tag(place)
    }

    /// The list can clear its selection, but some screen is always showing.
    private var selection: Binding<Screen?> {
        Binding { screen } set: { if let new = $0 { screen = new } }
    }

    /// In the theme's colors. The bar is what stands out, because the color behind is close to the sidebar's in some themes.
    private func highlight(_ place: Screen) -> some View {
        RoundedRectangle(cornerRadius: 8).fill(place == screen ? theme.selection : theme.clear)
            .overlay(alignment: .leading) {
                if place == screen { RoundedRectangle(cornerRadius: 2).fill(theme.accent).frame(width: 3).padding(.vertical, 3) }
            }
            .padding(.horizontal, -8)
            .padding(.vertical, -5)
            .background { NoListHighlight() }
    }

    private func line(_ name: String, _ balance: Money) -> some View {
        HStack {
            Text(name).font(theme.navigation).lineLimit(1)
            Spacer()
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

/// Turns off the list's own highlight. Its arrow keys still work.
private struct NoListHighlight: NSViewRepresentable {
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ finder: Finder, context: Context) { finder.turnOff() }

    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            turnOff()
        }

        func turnOff() {
            var view = superview
            while let current = view, !(current is NSTableView) { view = current.superview }
            if let list = view as? NSTableView, list.selectionHighlightStyle != .none { list.selectionHighlightStyle = .none }
        }
    }
}
