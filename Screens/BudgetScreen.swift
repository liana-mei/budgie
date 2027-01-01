import BudgieCore
import SwiftUI

/// Where money is given to categories and cards, a month or several at a time.
struct BudgetScreen: View {
    @Environment(\.theme) private var theme
    @Environment(\.undoManager) private var undoManager
    @AppStorage(CategoryLook.settingName) private var look = CategoryLook.badges
    @StateObject private var scrolled = SidewaysScroll()
    @ObservedObject var editor: BudgetEditor

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let sheet = editor.sheet {
                if sheet.categories.isEmpty && sheet.cards.isEmpty {
                    empty { ContentUnavailableView("No Categories Yet", systemImage: "tag") }
                } else {
                    GeometryReader { space in
                        table(sheet, BudgetWidths(sheet, visible: space.size.width, theme), space.size)
                    }
                }
            } else {
                empty {
                    ContentUnavailableView {
                        Label("No Budget Yet", systemImage: "envelope")
                    } actions: {
                        TextButton("Start in \(editor.thisMonth.title)") { editor.start() }
                    }
                }
            }
        }
        .background(theme.page)
        .navigationTitle("Budget")
        .toolbar(removing: .title)
        .confirmationDialog("Change \(editor.confirming?.slot.month.title ?? "")?",
                            isPresented: Binding { editor.confirming != nil } set: { if !$0 { editor.confirming = nil } },
                            presenting: editor.confirming) { change in
            Button("Change") { editor.confirm(change) }
            Button("Cancel", role: .cancel) { editor.close() }
        } message: { Text($0.message) }
    }

    private func empty(@ViewBuilder _ content: () -> some View) -> some View {
        content().frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                arrow("Earlier", "chevron.left", isOn: editor.canGoBack) { editor.goBack() }
                Text(editor.title).font(theme.title).foregroundStyle(theme.text).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                arrow("Later", "chevron.right", isOn: editor.canGoForward) { editor.goForward() }
                if !editor.isNow { TextButton("Today") { editor.goToNow() } }
                Spacer()
                if let sheet = editor.sheet {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("Ready to Assign").font(theme.body).foregroundStyle(theme.quiet)
                        BalanceText(money: sheet.readyToAssign, isTotal: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            HStack(spacing: 24) {
                ForEach(BudgetEditor.Span.allCases) { span in tab(span.rawValue, isChosen: span == editor.span) { editor.choose(span) } }
                if editor.span != .month {
                    Rectangle().fill(theme.line).frame(width: 1, height: theme.scaled(16))
                    tab("By Month", isChosen: !editor.isTotal) { editor.addUp(false) }
                    tab("Total", isChosen: editor.isTotal) { editor.addUp(true) }
                }
                Spacer()
                if let problem = editor.problem { Text(problem).font(theme.body).foregroundStyle(theme.moneyOut).lineLimit(1) }
            }
        }
        .padding([.horizontal, .top])
    }

    private func arrow(_ name: String, _ symbol: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(theme.body).foregroundStyle(isOn ? theme.accent : theme.line).padding(4).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .help(name)
        .accessibilityLabel(name)
    }

    private func tab(_ name: String, isChosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name)
                .font(theme.body)
                .foregroundStyle(isChosen ? theme.accent : theme.quiet)
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { if isChosen { Rectangle().fill(theme.accent).frame(height: 2) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // MARK: Table

    private func table(_ sheet: BudgetSheet, _ widths: BudgetWidths, _ visible: CGSize) -> some View {
        VStack(spacing: 0) {
            BudgetHeadings(sheet: sheet, widths: widths, scrolled: scrolled).frame(width: visible.width, alignment: .leading).clipped()
            Divider()
            ScrollViewReader { scroll in
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 0) {
                        // Nothing to see. It gives each month a place to scroll to.
                        HStack(spacing: 0) {
                            Rectangle().fill(theme.clear).frame(width: widths.name)
                            ForEach(sheet.columns, id: \.self) { Rectangle().fill(theme.clear).frame(width: widths.month).id($0) }
                        }
                        .frame(height: 4)
                        .accessibilityHidden(true)
                        // Every row is there, so Tab can reach a box that is out of sight. The box scrolls itself into view.
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(sheet.categories) { row($0, sheet, widths) }
                            if !sheet.cards.isEmpty {
                                cardHeading(sheet, widths)
                                ForEach(sheet.cards) { row($0, sheet, widths) }
                            }
                        }
                    }
                    .padding(.bottom)
                    .frame(width: max(visible.width, widths.total), alignment: .leading)
                    .frame(minHeight: max(0, visible.height - widths.headings), alignment: .top)
                }
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x + $0.contentInsets.leading } action: { scrolled.x = $1 }
                .onAppear { showNow(sheet, scroll) }
                .onChange(of: sheet.columns) { showNow(sheet, scroll) }
            }
        }
    }

    /// This month at the right, with the ones before it beside it.
    private func showNow(_ sheet: BudgetSheet, _ scroll: ScrollViewProxy) {
        let column = sheet.columns.first { $0.month == editor.thisMonth } ?? sheet.columns.last
        // After the new months have been laid out.
        if let column { DispatchQueue.main.async { scroll.scrollTo(column, anchor: .topTrailing) } }
    }

    private func row(_ line: BudgetSheet.Line, _ sheet: BudgetSheet, _ widths: BudgetWidths) -> some View {
        BudgetLineRow(line: line, columns: sheet.columns, widths: widths, look: look, open: editor.open.flatMap { $0.target == line.target ? $0 : nil },
                      editor: editor, scrolled: scrolled).equatable()
    }

    private func cardHeading(_ sheet: BudgetSheet, _ widths: BudgetWidths) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 0) {
            Pinned(scrolled: scrolled) {
                HStack(spacing: 6) {
                    Text("Cards").textCase(.uppercase).font(theme.body).foregroundStyle(theme.accent).accessibilityAddTraits(.isHeader)
                    HoverNote(text: "Money set aside for each card's bill. Buying with a card moves money here from the category. Paying the bill takes it out.",
                              isWarning: false)
                }
                .padding(.leading, BudgetWidths.margin)
                .frame(width: widths.name, alignment: .leading)
                .background(theme.page)
            }
            .zIndex(1)
            ForEach(sheet.columns, id: \.self) { _ in BudgetColumnNames(widths: widths, middle: "Activity") }
        }
        .padding(.top, 20)
        .padding(.bottom, 4)
    }
}

/// One category or card across the months. Typing in one row leaves the others alone, so it stays quick with many rows and months.
private struct BudgetLineRow: View, Equatable {
    @Environment(\.theme) private var theme
    let line: BudgetSheet.Line
    let columns: [BudgetSheet.Column]
    let widths: BudgetWidths
    let look: CategoryLook
    /// The box being typed in, if it is in this row.
    let open: BudgetSlot?
    /// Not watched here. Only the open box needs to know what is typed.
    let editor: BudgetEditor
    let scrolled: SidewaysScroll

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.line == b.line && a.columns == b.columns && a.widths == b.widths && a.look == b.look && a.open == b.open
    }

    var body: some View {
        HStack(spacing: 0) {
            Pinned(scrolled: scrolled) { name }.zIndex(1)
            ForEach(Array(columns.enumerated()), id: \.element) { index, column in
                let amounts = line.amounts[index], when = column.month?.title ?? "Total"
                HStack(spacing: widths.gap) {
                    if column.isBudgeted {
                        assigned(amounts.assigned, column.month, when)
                    } else {
                        nothing(widths.assigned)
                    }
                    if column.isBudgeted || !line.isCard {
                        amount(line.isCard ? -amounts.spent : amounts.spent, isQuiet: true)
                            .accessibilityLabel("\(line.isCard ? "Activity" : "Spent"), \(when)")
                            .accessibilityValue((line.isCard ? -amounts.spent : amounts.spent).dollars)
                    } else {
                        nothing(widths.amount)
                    }
                    if column.isBudgeted {
                        amount(amounts.available, isQuiet: false)
                            .accessibilityLabel("Available, \(when)")
                            .accessibilityValue(amounts.available.dollars)
                    } else {
                        nothing(widths.amount)
                    }
                }
                .padding(.trailing, widths.edge)
                .frame(width: widths.month, height: theme.scaled(28), alignment: .trailing)
                .overlay(alignment: .leading) { if columns.count > 1 { Rectangle().fill(theme.line).frame(width: 1) } }
            }
        }
        .frame(height: theme.scaled(28))
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1).opacity(0.5).accessibilityHidden(true) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(line.fullName)
    }

    /// Before the budget started.
    private func nothing(_ width: CGFloat) -> some View {
        Rectangle().fill(theme.clear).frame(width: width, height: 1).accessibilityHidden(true)
    }

    private var name: some View {
        HStack(spacing: 6) {
            if line.isCard {
                Text(line.name).font(theme.ledger).foregroundStyle(line.isArchived ? theme.quiet : theme.text).lineLimit(1)
            } else {
                CategoryMark(look: look, name: line.name, color: line.color, isQuiet: line.isArchived)
            }
            if line.id == .category(BudgetCategory.uncategorized.id) {
                HoverNote(text: "These transactions need a category. Money coming in counts here too, so it can hide some of the spending.")
            }
            if line.shortfall > .zero {
                HoverNote(text: "\(line.shortfall.dollars) more is needed here to pay everything this card owes.")
            }
        }
        .padding(.leading, BudgetWidths.margin + CGFloat(line.depth) * 22)
        .padding(.trailing, 8)
        .frame(width: widths.name, height: theme.scaled(28), alignment: .leading)
        .background(theme.page)
    }

    @ViewBuilder
    private func assigned(_ money: Money, _ month: BudgetMonth?, _ when: String) -> some View {
        if let target = line.target, let month {
            let slot = BudgetSlot(target, month)
            Group {
                if open == slot {
                    AssignedBox(editor: editor, name: "Assigned, \(line.fullName), \(when)")
                        .padding(.horizontal, 3)
                        .frame(height: theme.scaled(22))
                        .background { RoundedRectangle(cornerRadius: 5).fill(theme.page) }
                        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(theme.accent) }
                } else {
                    Button { editor.edit(slot) } label: {
                        amount(money, isQuiet: money == .zero)
                            .padding(.trailing, BudgetWidths.inset)
                            .frame(width: widths.assigned, height: theme.scaled(22), alignment: .trailing)
                            .background { RoundedRectangle(cornerRadius: 5).fill(theme.banner) }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Assigned, \(when)")
                    .accessibilityValue(money.dollars)
                }
            }
            .frame(width: widths.assigned)
        } else {
            amount(money, isQuiet: true)
                .padding(.trailing, BudgetWidths.inset)
                .frame(width: widths.assigned, alignment: .trailing)
                .accessibilityLabel("Assigned, \(when)")
                .accessibilityValue(money.dollars)
        }
    }

    private func amount(_ money: Money, isQuiet: Bool) -> some View {
        let fades = isQuiet || money == .zero
        return Text(money.dollars)
            .font(theme.ledger)
            .foregroundStyle(theme.balance(money < .zero, isQuiet: fades))
            .lineLimit(1)
            .frame(width: widths.amount, alignment: .trailing)
    }
}

private struct AssignedBox: View {
    @Environment(\.undoManager) private var undoManager
    @ObservedObject var editor: BudgetEditor
    let name: String

    var body: some View {
        EntryField(name: name, text: editor.text, isTrailing: true, ledgerUndo: undoManager, focusRequest: editor.focusRequest,
                   onReady: { _ in }, onType: editor.type, onFocus: {}, onCommand: editor.command)
    }
}

private extension BudgetSheet.Line {
    var isCard: Bool { if case .card = id { true } else { false } }
}

/// How wide each part of the budget is. The amounts share the space there is, and scroll sideways when it runs out.
struct BudgetWidths: Equatable {
    static let margin: CGFloat = 16
    /// Before each month.
    static let start: CGFloat = 4
    /// Between an assigned amount and the edge of its box, the same whether or not it is open.
    static let inset: CGFloat = 4

    let name: CGFloat
    let amount: CGFloat
    let gap: CGFloat
    /// After each month.
    let edge: CGFloat
    let headings: CGFloat
    private let count: Int

    init(_ sheet: BudgetSheet, visible: CGFloat, _ theme: Theme) {
        self.init(months: sheet.columns.count, visible: visible, longest: theme.amountWidth(max(9, sheet.longestAmount)), scale: theme.scale)
    }

    init(months: Int, visible: CGFloat, longest: CGFloat, scale: CGFloat) {
        count = max(1, months)
        gap = count > 1 ? 8 : 14
        edge = count > 1 ? 10 : Self.margin
        headings = ((count > 1 ? 56 : 32) * scale).rounded()
        let narrowest = (200 * scale).rounded(), around = Self.start + edge + 2 * gap + 2 * Self.inset
        let room = ((visible - narrowest) / CGFloat(count) - around) / 3
        amount = max(longest, min(room.rounded(.down), (120 * scale).rounded()))
        name = max(narrowest, visible - CGFloat(count) * (3 * amount + around))
    }

    /// The box around an assigned amount sticks out a little on both sides.
    var assigned: CGFloat { amount + 2 * Self.inset }
    var month: CGFloat { 3 * amount + 2 * Self.inset + 2 * gap + edge + Self.start }
    var total: CGFloat { name + CGFloat(count) * month }
}

/// Stays at the left edge while the months scroll past underneath.
private struct Pinned<Content: View>: View {
    @ObservedObject var scrolled: SidewaysScroll
    @ViewBuilder let content: Content

    var body: some View { content.offset(x: max(0, scrolled.x)) }
}

private struct BudgetColumnNames: View {
    @Environment(\.theme) private var theme
    let widths: BudgetWidths
    let middle: String
    /// For a total, the month that what is left comes from.
    var availableAsOf: BudgetMonth?

    var body: some View {
        HStack(spacing: widths.gap) {
            name("Assigned").padding(.trailing, BudgetWidths.inset).frame(width: widths.assigned, alignment: .trailing)
            name(middle)
            name("Available")
                .overlay(alignment: .leading) {
                    if let availableAsOf { HoverNote(text: "What is left at the end of \(availableAsOf.title).", isWarning: false) }
                }
        }
        .padding(.trailing, widths.edge)
        .frame(width: widths.month, alignment: .trailing)
    }

    private func name(_ text: String) -> some View {
        Text(text).font(theme.body).foregroundStyle(theme.quiet).lineLimit(1).frame(width: widths.amount, alignment: .trailing)
    }
}

/// Stays put when the rows scroll up and down, and moves with them sideways.
private struct BudgetHeadings: View {
    @Environment(\.theme) private var theme
    let sheet: BudgetSheet
    let widths: BudgetWidths
    @ObservedObject var scrolled: SidewaysScroll

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            Text("Category")
                .font(theme.body)
                .foregroundStyle(theme.quiet)
                .padding(.leading, BudgetWidths.margin)
                .padding(.bottom, 6)
                .frame(width: widths.name, height: widths.headings, alignment: .bottomLeading)
                .background(theme.page)
                .zIndex(1)
            HStack(spacing: 0) {
                ForEach(sheet.columns, id: \.self) { column in
                    VStack(alignment: .trailing, spacing: 4) {
                        if sheet.columns.count > 1, let month = column.month {
                            Text(month.title).font(theme.body).foregroundStyle(theme.accent).lineLimit(1).padding(.trailing, widths.edge)
                        }
                        BudgetColumnNames(widths: widths, middle: "Spent", availableAsOf: sheet.availableAsOf)
                    }
                }
            }
            .padding(.bottom, 6)
            // Wider than the window, which would otherwise cut the names of the months short.
            .fixedSize(horizontal: true, vertical: false)
            .offset(x: -scrolled.x)
        }
        .frame(height: widths.headings, alignment: .bottom)
    }
}
