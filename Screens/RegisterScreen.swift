import BudgieCore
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

/// One account's transactions, or everyone's. You type straight into its rows.
struct RegisterScreen: View {
    @Environment(\.theme) private var theme
    @Environment(\.undoManager) private var undoManager
    @AppStorage(AmountColumns.settingName) private var columns = AmountColumns.outAndIn
    @AppStorage(ColumnChanges.settingName) private var columnChanges = ColumnChanges()
    @ObservedObject var editor: RegisterEditor

    let title: String
    /// Nil when the list covers every account.
    let balance: Money?
    let rows: [RegisterRow]
    let ledger: Ledger
    @Binding var search: String

    private static let newRow = "new"

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(theme.title).foregroundStyle(theme.text).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let balance { BalanceText(money: balance, isTotal: true) }
            }
            .padding()
            GeometryReader { space in
                let widths = RegisterColumnWidths(width: space.size.width, showsAccount: balance == nil, columns: columns,
                                                  changes: columnChanges)
                VStack(spacing: 0) {
                    headings(widths)
                    Divider()
                    list(widths)
                }
            }
        }
        .background(theme.page)
        .searchable(text: $search, prompt: "Payee, category or amount")
        // Other apps can read a window's title, so it never holds an account name.
        .navigationTitle("Register")
        .toolbar(removing: .title)
        .sheet(item: $editor.newCategory) { _ in NewCategorySheet(editor: editor) }
        .onAppear { editor.undoManager = undoManager }
        .onChange(of: undoManager) { editor.undoManager = undoManager }
    }

    // MARK: List

    private func list(_ widths: RegisterColumnWidths) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if editor.target == .new {
                        EntryRow(editor: editor, widths: widths, columns: columns, ledger: ledger).id(Self.newRow)
                    }
                    ForEach(rows) { row in
                        if editor.target == .row(row.id) {
                            EntryRow(editor: editor, widths: widths, columns: columns, ledger: ledger)
                        } else {
                            finished(row, widths)
                        }
                    }
                }
            }
            .onChange(of: editor.target) { if editor.target == .new { scroll.scrollTo(Self.newRow, anchor: .top) } }
            .onChange(of: editor.selected) { if editor.target == nil, let id = editor.selected { scroll.scrollTo(id) } }
        }
        .background {
            ListKeys(focusRequest: editor.focus.place == nil && editor.focus.request > 0 ? editor.focus.request : nil) {
                editor.listCommand($0, rows: rows)
            }
        }
        .overlayPreferenceValue(FocusedBox.self) { box in
            GeometryReader { space in
                if let box, !editor.suggestions.isEmpty {
                    let frame = space[box], height = SuggestionList.height(editor.suggestions.count)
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

    private func headings(_ widths: RegisterColumnWidths) -> some View {
        HStack(spacing: RegisterColumnWidths.gap) {
            ForEach(widths.columns, id: \.self) { column in
                Text(column.title)
                    .font(theme.body)
                    .foregroundStyle(theme.quiet)
                    .lineLimit(1)
                    .frame(width: widths[column], alignment: column.isMoney ? .trailing : .leading)
                    .overlay(alignment: .trailing) {
                        if column != widths.columns.last {
                            // Sits in the gap after the heading.
                            ColumnEdge(column: column, widths: widths, changes: $columnChanges)
                                .offset(x: RegisterColumnWidths.gap)
                        }
                    }
            }
        }
        .padding(.horizontal, RegisterColumnWidths.margin)
        .padding(.bottom, 6)
    }

    private func finished(_ row: RegisterRow, _ widths: RegisterColumnWidths) -> some View {
        HStack(spacing: RegisterColumnWidths.gap) {
            cell(row.date.text, widths[.date])
            if balance == nil { cell(row.account, widths[.account]) }
            cell(row.payee, widths[.payee])
            cell(row.detail, widths[.category])
            cell(row.memo, widths[.memo])
            if columns == .signed {
                amount(row.amount.dollars, row.amount, widths[.signed])
            } else {
                amount(row.amount < .zero ? row.amount.size : "", row.amount, widths[.outflow])
                amount(row.amount < .zero ? "" : row.amount.size, row.amount, widths[.inflow])
            }
            if let balance = row.balance { BalanceText(money: balance).frame(width: widths[.balance], alignment: .trailing) }
        }
        .padding(.horizontal, RegisterColumnWidths.margin)
        .frame(height: 26)
        .background(row.id == editor.selected ? theme.selection : theme.page)
        .overlay(alignment: .bottom) { Divider() }
        .contentShape(.rect)
        .onTapGesture(count: 2) { editor.beginEditing(row.id) }
        .simultaneousGesture(TapGesture().onEnded { editor.select(row.id) })
        .contextMenu {
            Button("Edit") { editor.beginEditing(row.id) }
            Button("Delete") { editor.delete(row.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(row.id == editor.selected ? .isSelected : [])
        .accessibilityAction(named: "Edit") { editor.beginEditing(row.id) }
        .accessibilityAction(named: "Delete") { editor.delete(row.id) }
    }

    private func cell(_ text: String, _ width: CGFloat) -> some View {
        Text(text).font(theme.ledger).foregroundStyle(theme.text).lineLimit(1).help(text).frame(width: width, alignment: .leading)
    }

    private func amount(_ text: String, _ money: Money, _ width: CGFloat) -> some View {
        Text(text).font(theme.ledger).foregroundStyle(theme.money(money.cents)).lineLimit(1).frame(width: width, alignment: .trailing)
    }
}

extension RegisterRow {
    /// Every word must appear somewhere in the row. Amounts match with or without the dollar sign and commas.
    func matches(_ search: String) -> Bool {
        let places = [date.text, account, payee, memo, detail, amount.size, amount.size.filter { $0 != "," }]
        return search.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            places.contains { $0.localizedStandardContains(String(word)) }
        }
    }
}
