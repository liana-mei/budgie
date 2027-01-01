import BudgieCore
import Combine
import SwiftUI

/// The parts of All Transactions, from the top.
enum RegisterSection: String, Identifiable {
    case pending = "Pending", review = "To Review", ledger = "Ledger"

    var id: Self { self }

    private init(_ row: RegisterRow) { self = row.isPending ? .pending : row.isToReview ? .review : .ledger }

    /// The rows already come in this order.
    static func all(_ rows: [RegisterRow]) -> [(section: RegisterSection, rows: [RegisterRow])] {
        rows.reduce(into: []) { found, row in
            let section = RegisterSection(row)
            if found.last?.section == section { found[found.count - 1].rows.append(row) } else { found.append((section, [row])) }
        }
    }
}

/// What a transaction could be joined to.
struct MatchChoice: Identifiable, Equatable, Redacted {
    let match: Match
    /// The other transaction: its payee, date and amount, after the account if that is a different one.
    let name: String
    /// Worth pointing out. Otherwise it is only listed in the menu.
    let isLikely: Bool

    var id: Match { match }

    /// For each transaction, the nearest in time first.
    static func all(in ledger: Ledger, dates: DateStyle) -> [RecordID<LedgerTransaction>: [MatchChoice]] {
        var found: [RecordID<LedgerTransaction>: [(date: CalendarDay, choice: MatchChoice)]] = [:]
        for match in ledger.possibleMatches() {
            guard let kept = ledger.transactions[match.kept], let absorbed = ledger.transactions[match.absorbed] else { continue }
            let isLikely = match.kind != .pending || kept.payee == absorbed.payee
            for (entry, other) in [(kept, absorbed), (absorbed, kept)] {
                let line = other.lines.first { $0.account != nil }
                let account = match.kind == .transfer ? line?.account.flatMap { ledger.accounts[$0]?.name } : nil
                let name = [account, other.payee, dates.text(other.date), line?.amount.size].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
                found[entry.id, default: []].append((other.date, MatchChoice(match: match, name: name, isLikely: isLikely)))
            }
        }
        return found.mapValues { $0.sorted { ($0.date, $0.choice.name) < ($1.date, $1.choice.name) }.map(\.choice) }
    }
}

/// Above each part of All Transactions.
struct SectionHeading: View {
    @Environment(\.theme) private var theme
    let section: RegisterSection
    let count: Int
    let picked: Int
    let approve: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(section.rawValue).textCase(.uppercase).foregroundStyle(theme.accent).accessibilityAddTraits(.isHeader)
            if section != .ledger { Text("\(count)").foregroundStyle(theme.quiet) }
            if section == .review { TextButton(picked > 1 ? "Approve \(picked)" : "Approve All", action: approve) }
            Spacer()
        }
        .font(theme.body)
        .padding(.horizontal, RegisterColumnWidths.margin)
        .frame(height: theme.scaled(40), alignment: .center)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Marks a row to review. Pointing at it turns it into a check mark, and clicking it approves.
struct ReviewDot: View {
    @MainActor private final class Pointer: ObservableObject { @Published var isOver = false }

    @Environment(\.theme) private var theme
    @StateObject private var pointer = Pointer()
    let approve: () -> Void

    var body: some View {
        Button(action: approve) {
            ZStack {
                if pointer.isOver {
                    Image(systemName: "checkmark.circle").font(theme.body).foregroundStyle(theme.accent)
                } else {
                    Circle().fill(theme.accent).frame(width: theme.scaled(8), height: theme.scaled(8))
                }
            }
            // All of it can be clicked, not only the dot.
            .frame(width: RegisterColumnWidths.icon, height: theme.scaled(25))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { pointer.isOver = $0 }
        .help("Approve")
        .accessibilityLabel("To review")
    }
}

/// Says that a transaction was joined to another, or could be. Clicking it offers what can be done about it.
struct MatchTag: View {
    @Environment(\.theme) private var theme
    @ObservedObject var editor: RegisterEditor
    let row: RegisterRow
    let choices: [MatchChoice]
    let isShort: Bool

    /// Whether there is anything to say about it.
    static func isNeeded(_ row: RegisterRow, _ choices: [MatchChoice]) -> Bool {
        (row.isMatched && row.isToReview) || choices.contains(where: \.isLikely)
    }

    var body: some View {
        if row.isMatched && row.isToReview {
            tag("Matched", "link") {
                Button("Separate") { editor.separate(row.id.transaction) }
                Button("Show Source") { editor.showSource(of: row.id) }
            }
        } else if choices.contains(where: \.isLikely) {
            tag("Possible match", "questionmark") { MatchButtons(editor: editor, choices: choices) }
        }
    }

    private func tag(_ name: String, _ symbol: String, @ViewBuilder _ actions: () -> some View) -> some View {
        Menu(content: actions) {
            Group { if isShort { Image(systemName: symbol) } else { Text(name) } }.font(theme.body).foregroundStyle(theme.accent)
        }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.horizontal, 7)
            .background { Capsule().fill(theme.banner) }
            .help(name)
            .accessibilityLabel(name)
    }
}

struct MatchButtons: View {
    let editor: RegisterEditor
    let choices: [MatchChoice]

    var body: some View {
        Section("Match with") {
            ForEach(choices) { choice in Button(choice.name) { editor.join(choice.match) } }
        }
    }
}
