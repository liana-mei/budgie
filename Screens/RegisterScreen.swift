import AppKit
import BudgieCore
import BudgieStorage
import SwiftUI

/// How amounts are shown. Kept in the app's own settings, not in the ledger.
enum AmountColumns: String, CaseIterable, Identifiable {
    case outAndIn, signed

    static let settingName = "amountColumns"

    var id: Self { self }
    var name: String {
        switch self {
        case .outAndIn: "Outflow and Inflow"
        case .signed: "One column, plus and minus"
        }
    }
}

/// Transactions that were just imported.
struct Arrival: Equatable {
    let added: Set<RecordID<LedgerTransaction>>
    /// These were already in the list as pending.
    let settled: Set<RecordID<LedgerTransaction>>
    /// The added ones are still hidden, about to slide in.
    var isWaiting: Bool

    func hides(_ row: RegisterRow) -> Bool { isWaiting && added.contains(row.id.transaction) }
    func marks(_ row: RegisterRow) -> Bool { added.contains(row.id.transaction) || settled.contains(row.id.transaction) }
}

/// One account's transactions, or everyone's. You type straight into its rows.
struct RegisterScreen: View {
    @Environment(\.theme) private var theme
    @Environment(\.undoManager) private var undoManager
    @AppStorage(AmountColumns.settingName) private var columns = AmountColumns.outAndIn
    @AppStorage(DateStyle.settingName) private var dates = DateStyle()
    @AppStorage(CategoryLook.settingName) private var look = CategoryLook.badges
    @AppStorage(ColumnChoices.settingName) private var choices = ColumnChoices()
    @AppStorage(ColumnChanges.settingName) private var columnChanges = ColumnChanges()
    @StateObject private var scrolled = SidewaysScroll()
    @ObservedObject var editor: RegisterEditor

    let title: String
    /// Nil when the list covers every account.
    let balance: Money?
    let rows: [RegisterRow]
    /// From every row, not just the ones found by a search, so searching doesn't move the columns.
    let longest: LongestAmounts
    let ledger: Ledger
    /// What each transaction could be joined to.
    let matches: [RecordID<LedgerTransaction>: [MatchChoice]]
    var arrival: Arrival?
    let search: String
    /// Set when only part of a chart is listed.
    var part: ChartPart?
    var showEverything: () -> Void = {}

    private static let newRow = "new"
    /// Centers the icons between the edge and the date.
    private static let iconStart = (RegisterColumnWidths.start - RegisterColumnWidths.icon) / 2

    /// Without any colors, the names line up with the heading.
    private var showsDots: Bool { ledger.categories.values.contains { $0.color != nil && $0.color != .blank } }

    var body: some View {
        HStack(spacing: 0) {
            register
            if editor.newCategory != nil {
                Divider()
                NewCategoryPanel(form: Binding { editor.newCategory?.form ?? CategoryForm() } set: { editor.newCategory?.form = $0 }, ledger: ledger,
                                 ledgerUndo: nil, add: editor.addCategory, cancel: editor.closeNewCategory)
            } else if let source {
                Divider()
                SourcePanel(source: source, separate: { editor.separate(source.id, only: $0) }, close: editor.closeSource)
            }
        }
        .background(theme.page)
        // Other apps can read a window's title, so it never holds an account name.
        .navigationTitle("Register")
        .toolbar(removing: .title)
        .onAppear { editor.undoManager = undoManager }
        .onChange(of: undoManager) { editor.undoManager = undoManager }
    }

    private var source: TransactionSource? { editor.shownSource.flatMap(ledger.source) }

    private var register: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(theme.title).foregroundStyle(theme.text).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if let part {
                    Button(action: showEverything) {
                        HStack(spacing: 6) {
                            Text(part.title).lineLimit(1)
                            Image(systemName: "xmark")
                        }
                        .font(theme.body)
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background { Capsule().fill(theme.banner) }
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .help("Show all transactions")
                    .accessibilityLabel("\(part.title). Show all transactions")
                }
                Spacer()
                if let balance { BalanceText(money: balance, isTotal: true) }
            }
            .padding()
            GeometryReader { space in
                // The columns keep their widths beside the panel, so nothing jumps or gets cut short.
                let widths = RegisterColumnWidths(width: space.size.width + (editor.newCategory == nil && source == nil ? 0 : theme.panelWidth),
                                                  showsAccount: balance == nil, columns: columns, hidden: choices[showsAccount: balance == nil],
                                                  dateWidth: theme.ledgerWidth(dates.longest),
                                                  amountWidths: longest.widths(theme), changes: columnChanges)
                VStack(spacing: 0) {
                    RegisterHeadings(widths: widths, visible: space.size.width, scrolled: scrolled, showsAccount: balance == nil,
                                     choices: $choices, changes: $columnChanges)
                    Divider()
                    GeometryReader { list(widths, $0.size) }
                }
            }
        }
    }

    // MARK: List

    private func list(_ widths: RegisterColumnWidths, _ visible: CGSize) -> some View {
        ScrollViewReader { scroll in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(spacing: 0) {
                    if editor.target == .new {
                        entry(widths, visible.width).id(Self.newRow)
                    }
                    if balance == nil, rows.contains(where: { $0.isPending || $0.isToReview }) {
                        ForEach(RegisterSection.all(rows), id: \.section) { section, rows in
                            SectionHeading(section: section, count: rows.count, picked: picked.count) { approve(picked.count > 1 ? picked : Set(rows.map(\.id))) }
                            lines(rows, widths, visible.width)
                        }
                    } else {
                        lines(rows, widths, visible.width)
                    }
                }
                .frame(width: max(visible.width, widths.total))
                // A few rows stay at the top. More than fit make it taller, so it scrolls.
                .frame(minHeight: visible.height, alignment: .top)
            }
            // The list also runs under the sidebar, and its offset counts from there. Without the inset, the headings
            // would sit a sidebar's width away from their columns.
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x + $0.contentInsets.leading } action: { scrolled.x = $1 }
            .onChange(of: arrival) { old, new in
                // The newest one, if it is out of sight.
                if old?.isWaiting != false, let new, !new.isWaiting, let first = rows.first(where: new.marks) { scroll.scrollTo(first.id) }
            }
            .onChange(of: editor.target) { if editor.target == .new { scroll.scrollTo(Self.newRow, anchor: .topLeading) } }
            .onChange(of: editor.selected) { if editor.target == nil, let id = editor.selected { scroll.scrollTo(id) } }
        }
        .background {
            ListKeys(focusRequest: editor.focus.place == nil && editor.focus.request > 0 ? editor.focus.request : nil, onReady: editor.listReady) {
                editor.listCommand($0, rows: rows)
            }
        }
        .overlayPreferenceValue(FocusedBox.self) { box in
            GeometryReader { space in
                if let box, !editor.suggestions.isEmpty {
                    let frame = space[box], height = SuggestionList.height(editor.suggestions.count, theme)
                    // Opens upwards when there is no room below.
                    let fits = frame.maxY + height <= space.size.height || frame.minY < height
                    SuggestionList(editor: editor)
                        .frame(width: max(frame.width, 260))
                        .offset(x: min(frame.minX, max(0, space.size.width - 260)), y: fits ? frame.maxY : frame.minY - height)
                }
            }
        }
        .overlay {
            if rows.isEmpty && editor.target == nil {
                if search.isEmpty {
                    ContentUnavailableView("No Transactions Yet", systemImage: "list.bullet")
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
    }

    @ViewBuilder private func lines(_ rows: [RegisterRow], _ widths: RegisterColumnWidths, _ visible: CGFloat) -> some View {
        ForEach(rows) { row in
            if editor.target == .row(row.id) {
                entry(widths, visible)
            } else {
                finished(row, widths)
            }
        }
    }

    /// Left out if a search has hidden them since.
    private var picked: Set<RegisterRow.ID> {
        editor.picked.isEmpty ? [] : editor.picked.intersection(rows.lazy.filter(\.isToReview).map(\.id))
    }

    private func approve(_ ids: Set<RegisterRow.ID>) { editor.approve(ids, in: rows) }

    private func entry(_ widths: RegisterColumnWidths, _ visible: CGFloat) -> some View {
        EntryRow(editor: editor, scrolled: scrolled, visible: visible, widths: widths, columns: columns, ledger: ledger)
    }

    private func finished(_ row: RegisterRow, _ widths: RegisterColumnWidths) -> some View {
        let isHidden = arrival?.hides(row) ?? false
        let isSelected = row.id == editor.selected || editor.picked.contains(row.id)
        let isMarked = isSelected || arrival?.marks(row) == true
        return HStack(spacing: RegisterColumnWidths.gap) {
            cell(dates.text(row.date), widths[.date])
            if widths.shows(.account) { cell(row.account, widths[.account]) }
            if widths.shows(.payee) { payee(row, widths[.payee]) }
            if widths.shows(.category) {
                category(row, widths[.category])
                    .contentShape(.rect)
                    .onTapGesture(count: 2) { editor.beginEditing(row.id, at: .category) }
            }
            if widths.shows(.memo) { cell(row.memo, widths[.memo]) }
            if columns == .signed {
                amount(row.amount.dollars, row, widths[.signed])
            } else {
                amount(row.amount < .zero ? row.amount.size : "", row, widths[.outflow])
                amount(row.amount < .zero ? "" : row.amount.size, row, widths[.inflow])
            }
            if widths.shows(.balance) {
                Group { if let balance = row.balance { BalanceText(money: balance) } else { plain("") } }
                    .frame(width: widths[.balance], alignment: .trailing)
            }
            if widths.shows(.source) {
                Button { editor.showSource(of: row.id) } label: {
                    Text(row.isImported ? "Imported" : "Manual").font(theme.ledger).foregroundStyle(theme.accent).lineLimit(1).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .frame(width: widths[.source], alignment: .leading)
            }
        }
        .padding(.leading, RegisterColumnWidths.start)
        .padding(.trailing, RegisterColumnWidths.margin)
        .frame(height: theme.scaled(26))
        .overlay(alignment: .leading) {
            if row.isPending {
                Image(systemName: "clock").font(theme.ledger).foregroundStyle(theme.quiet)
                    .help("Pending, so it isn't in the balance yet.")
                    .accessibilityLabel("Pending")
                    .frame(width: RegisterColumnWidths.icon)
                    .padding(.leading, Self.iconStart)
            }
        }
        .background(isMarked ? theme.selection : theme.page)
        .overlay(alignment: .bottom) { Divider() }
        // Everything in the row moves as one, and so does the row.
        .geometryGroup()
        .frame(height: isHidden ? 0 : theme.scaled(26), alignment: .bottom)
        .clipped()
        .opacity(isHidden ? 0 : 1)
        .geometryGroup()
        .contentShape(.rect)
        .onTapGesture(count: 2) { editor.beginEditing(row.id) }
        .simultaneousGesture(TapGesture().onEnded {
            let keys = NSEvent.modifierFlags
            if keys.contains(.command) || keys.contains(.shift) { editor.pick(row.id, in: rows, isRange: keys.contains(.shift)) } else { editor.select(row.id) }
        })
        // Outside what selects the row, because an approved row moves away.
        .overlay(alignment: .leading) {
            if row.isToReview && !isHidden {
                ReviewDot { approve([row.id]) }
                    .frame(width: RegisterColumnWidths.icon)
                    .padding(.leading, Self.iconStart)
            }
        }
        .contextMenu {
            if row.isToReview {
                let isPicked = picked.count > 1 && picked.contains(row.id)
                Button(isPicked ? "Approve \(picked.count)" : "Approve") { approve(isPicked ? picked : [row.id]) }
            }
            if let choices = matches[row.id.transaction] { Menu("Match") { MatchButtons(editor: editor, choices: choices) } }
            if row.isMatched { Button("Separate") { editor.separate(row.id.transaction) } }
            if row.isToReview || row.isMatched || matches[row.id.transaction] != nil { Divider() }
            Button("Edit") { editor.beginEditing(row.id) }
            Button("Show Source") { editor.showSource(of: row.id) }
            Button("Delete") { editor.delete(row.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: "Edit") { editor.beginEditing(row.id) }
        .accessibilityAction(named: "Show Source") { editor.showSource(of: row.id) }
        .accessibilityAction(named: "Delete") { editor.delete(row.id) }
    }

    private func payee(_ row: RegisterRow, _ width: CGFloat) -> some View {
        HStack(spacing: 6) {
            let choices = matches[row.id.transaction] ?? []
            if MatchTag.isNeeded(row, choices) {
                // The whole label if there is room beside the payee.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        plain(row.payee).fixedSize()
                        MatchTag(editor: editor, row: row, choices: choices, isShort: false)
                    }
                    HStack(spacing: 6) {
                        plain(row.payee)
                        MatchTag(editor: editor, row: row, choices: choices, isShort: true)
                    }
                }
            } else {
                plain(row.payee)
            }
        }
        .help(row.payee)
        .frame(width: width, alignment: .leading)
    }

    private func cell(_ text: String, _ width: CGFloat) -> some View {
        Text(text).font(theme.ledger).foregroundStyle(theme.text).lineLimit(1).help(text).frame(width: width, alignment: .leading)
    }

    /// Just the names, to save space. Pointing at them shows where they are nested.
    private func category(_ row: RegisterRow, _ width: CGFloat) -> some View {
        HStack(spacing: 6) {
            switch look {
            case .badges:
                if row.categories.isEmpty {
                    plain(row.transfer)
                } else if !row.transfer.isEmpty {
                    // There's no room for both names. Pointing at it shows the account.
                    Text(RegisterRow.transferMark).font(theme.ledger).foregroundStyle(theme.quiet).fixedSize().accessibilityLabel(row.transfer.spellingOutTransfers)
                }
                // More than two would leave no room for the names.
                ForEach(row.categories.prefix(2)) { CategoryMark(look: look, name: $0.name, color: $0.color) }
                if row.categories.count > 2 { plain("+\(row.categories.count - 2)").fixedSize() }
            case .dots:
                if showsDots { CategoryDots(colors: row.colors) }
                plain(row.detail)
            }
        }
        .help(row.fullDetail)
        .frame(width: width, alignment: .leading)
    }

    private func plain(_ text: String) -> some View {
        Text(text).font(theme.ledger).foregroundStyle(theme.text).lineLimit(1).accessibilityLabel(text.spellingOutTransfers)
    }

    private func amount(_ text: String, _ row: RegisterRow, _ width: CGFloat) -> some View {
        Text(text).font(theme.ledger).foregroundStyle(theme.amount(row)).lineLimit(1).frame(width: width, alignment: .trailing)
    }
}

/// How far the register is scrolled to the right. Kept apart from the list, so scrolling doesn't redraw every row.
@MainActor
final class SidewaysScroll: ObservableObject {
    @Published var x: CGFloat = 0
}

/// The headings stay put when the rows scroll up and down, and move with them sideways.
private struct RegisterHeadings: View {
    @Environment(\.theme) private var theme
    let widths: RegisterColumnWidths
    let visible: CGFloat
    @ObservedObject var scrolled: SidewaysScroll
    let showsAccount: Bool
    @Binding var choices: ColumnChoices
    @Binding var changes: ColumnChanges

    var body: some View {
        HStack(spacing: RegisterColumnWidths.gap) {
            ForEach(widths.columns, id: \.self) { column in
                Text(column.title)
                    .font(theme.body)
                    .foregroundStyle(theme.quiet)
                    .lineLimit(1)
                    .frame(width: widths[column], alignment: column.isMoney ? .trailing : .leading)
                    .overlay(alignment: .trailing) {
                        // Sits in the gap after the heading. One scrolled out of sight can't be grabbed.
                        if edge(of: column) > scrolled.x {
                            ColumnEdge(column: column, widths: widths, changes: $changes).offset(x: RegisterColumnWidths.gap)
                        }
                    }
            }
        }
        .padding(.leading, RegisterColumnWidths.start)
        .padding(.trailing, RegisterColumnWidths.margin)
        .padding(.bottom, 6)
        .offset(x: -scrolled.x)
        .frame(width: visible, alignment: .leading)
        .clipped()
        .contentShape(.rect)
        .contextMenu { toggles }
        .overlay(alignment: .topTrailing) {
            // In the margin, so it covers no heading until the register is scrolled.
            Menu { toggles } label: {
                Image(systemName: "slider.horizontal.3").foregroundStyle(theme.quiet)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .background(theme.page)
            .help("Choose columns")
            .accessibilityLabel("Choose columns")
        }
    }

    private var toggles: some View {
        ForEach(ColumnChoices.choices(showsAccount: showsAccount), id: \.self) { column in
            Toggle(column.title, isOn: Binding { widths.shows(column) } set: { show(column, $0) })
        }
    }

    /// The other columns keep the widths they were dragged to.
    private func show(_ column: RegisterColumn, _ isShown: Bool) {
        let old = changes[widths.columns]
        var hidden = choices[showsAccount: showsAccount]
        if isShown { hidden.remove(column) } else { hidden.insert(column) }
        choices[showsAccount: showsAccount] = hidden
        let new = widths.columns.contains(.signed) ? AmountColumns.signed : .outAndIn
        let columns = RegisterColumnWidths(width: visible, showsAccount: showsAccount, columns: new, hidden: hidden).columns
        changes[columns] = old.filter { columns.contains($0.key) }
    }

    private func edge(of column: RegisterColumn) -> CGFloat {
        let before = widths.columns.prefix { $0 != column }
        return RegisterColumnWidths.start + before.map { widths[$0] + RegisterColumnWidths.gap }.reduce(0, +) + widths[column]
    }
}
