import BudgieCore
import SwiftUI

/// The row being typed, in the same columns as the finished ones, with any extra lines below it.
struct EntryRow: View {
    @Environment(\.theme) private var theme
    @AppStorage(CategoryLook.settingName) private var look = CategoryLook.badges
    @ObservedObject var editor: RegisterEditor
    @ObservedObject var scrolled: SidewaysScroll
    /// The width on screen, which can be less than the row's.
    let visible: CGFloat
    let widths: RegisterColumnWidths
    let columns: AmountColumns
    let ledger: Ledger

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Above the boxes, so the suggestions never cover it.
            if let problem = editor.problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(theme.body).foregroundStyle(theme.moneyOut)
                    .offset(x: scrolled.x)
            }
            HStack(spacing: RegisterColumnWidths.gap) {
                ForEach(places, id: \.column) { field($0.place, widths[$0.column], isTrailing: $0.column.isMoney) }
                if widths.shows(.balance) { Spacer().frame(width: widths[.balance]) }
            }
            if places.contains(where: { editor.importedText(at: $0.place) != nil }) { importedValues }
            if !hidden.isEmpty { hiddenBoxes }
            if editor.draft?.needsTransferCategory(in: ledger) == true {
                line("Category") { field(.transferCategory, categoryWidth) }
            }
            if editor.draft?.choice == .split { splits }
            footer
        }
        .padding(.leading, RegisterColumnWidths.start)
        .padding(.trailing, RegisterColumnWidths.margin)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.selection)
    }

    private static let words: [(column: RegisterColumn, place: EntryPlace)] = [(.account, .account), (.payee, .payee), (.category, .category), (.memo, .memo)]

    /// The boxes of the first line, in order.
    private var places: [(column: RegisterColumn, place: EntryPlace)] {
        [(.date, .date)] + Self.words.filter { widths.shows($0.column) } + (columns == .signed ? [(.signed, .signed)] : [(.outflow, .outflow), (.inflow, .inflow)])
    }

    /// Under the boxes, only where the saved value is different.
    private var importedValues: some View {
        HStack(spacing: RegisterColumnWidths.gap) {
            ForEach(places, id: \.column) { box in
                imported(editor.importedText(at: box.place) ?? "", widths[box.column], isTrailing: box.column.isMoney)
            }
        }
    }

    private func imported(_ text: String, _ width: CGFloat, isTrailing: Bool = false) -> some View {
        Text(text).font(theme.ledger).foregroundStyle(theme.quiet).lineLimit(1)
            .help(text.isEmpty ? "" : "Imported: \(text)")
            .accessibilityLabel("Imported: \(text)")
            .accessibilityHidden(text.isEmpty)
            .padding(.horizontal, 4)
            .frame(width: width, alignment: isTrailing ? .trailing : .leading)
    }

    /// A hidden column's box still has to be filled in, so it goes on a line of its own. An empty memo doesn't.
    private var hidden: [(column: RegisterColumn, place: EntryPlace)] {
        Self.words.filter { !widths.shows($0.column) && ($0.column != .account || editor.showsAccount) && ($0.column != .memo || !editor.skipsMemo) }
    }

    private var hiddenBoxes: some View {
        let gap = RegisterColumnWidths.gap
        let share = (visible - RegisterColumnWidths.start - RegisterColumnWidths.margin + gap) / CGFloat(hidden.count) - gap
        return HStack(spacing: gap) {
            ForEach(hidden, id: \.column) { box in
                VStack(alignment: .leading, spacing: 2) {
                    Text(box.column.title).font(theme.ledger).foregroundStyle(theme.quiet)
                    field(box.place, min(share, 320))
                    if let text = editor.importedText(at: box.place) { imported(text, min(share, 320)) }
                }
            }
        }
        .offset(x: scrolled.x)
    }

    private var categoryWidth: CGFloat { widths.shows(.category) ? widths[.category] : 200 }
    /// Under the memo, beside each split's category.
    private var removeWidth: CGFloat { widths.shows(.memo) ? widths[.memo] : 20 }

    /// Lines up under the category column.
    private func line(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: RegisterColumnWidths.gap) {
            Text(label)
                .font(theme.ledger)
                .foregroundStyle(theme.quiet)
                .lineLimit(1)
                .frame(width: indent, alignment: .trailing)
            content()
        }
    }

    private var indent: CGFloat {
        // The amounts of a split stay under the amounts above it.
        let words = widths.columns.prefix { !$0.isMoney }.map { widths[$0] + RegisterColumnWidths.gap }.reduce(0, +)
        return max(60, words - categoryWidth - removeWidth - RegisterColumnWidths.gap * 3)
    }

    @ViewBuilder private var splits: some View {
        ForEach(editor.draft?.parts ?? []) { part in
            line("Split") {
                field(.part(part.id, .category), categoryWidth)
                Button("Remove This Line", systemImage: "minus.circle") { editor.removePart(part.id) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.quiet)
                    .frame(width: removeWidth, alignment: .leading)
                if columns == .signed {
                    field(.part(part.id, .signed), widths[.signed], isTrailing: true)
                } else {
                    field(.part(part.id, .outflow), widths[.outflow], isTrailing: true)
                    field(.part(part.id, .inflow), widths[.inflow], isTrailing: true)
                }
            }
        }
        if let left = editor.draft?.unassigned(columns), left != .zero {
            line("") {
                Text("Left to assign: \(left.size)").font(theme.ledger).foregroundStyle(theme.moneyOut)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: RegisterColumnWidths.gap) {
            Spacer()
            TextButton("Cancel") { editor.cancel() }
            TextButton("Save") { editor.commit() }
        }
        .font(theme.body)
        .controlSize(.small)
        // Stays in view however far the row is scrolled.
        .frame(width: visible - RegisterColumnWidths.start - RegisterColumnWidths.margin)
        .offset(x: scrolled.x)
    }

    private func field(_ place: EntryPlace, _ width: CGFloat, isTrailing: Bool = false) -> some View {
        let isFocused = editor.focus.place == place, category = editor.draft?.category(at: place)
        let color = category.flatMap { id in ledger.categoryTree().first { $0.id == id }?.color }
        return HStack(spacing: 6) {
            if look == .dots, let color { CategoryDots(colors: [color]) }
            EntryField(name: place.name, text: editor.text(at: place), isTrailing: isTrailing,
                       ledgerUndo: editor.undoFromBoxes,
                       focusRequest: isFocused ? editor.focus.request : nil,
                       onReady: { editor.ready(place, $0) }) {
                editor.type($0, at: place)
            } onFocus: {
                editor.focused(place)
            } onCommand: {
                editor.command($0, at: place)
            }
        }
        .padding(.horizontal, 4)
        .frame(width: width, height: theme.scaled(22))
        .background {
            // While the cursor is here the whole box is the badge, so the text can still be changed.
            if look == .badges, category != nil, isFocused { RoundedRectangle(cornerRadius: 4).fill(theme.badge(color)).padding(2) }
        }
        .overlay {
            // Covers the plain text, and lets clicks through to it.
            if look == .badges, category != nil, !isFocused {
                CategoryMark(look: look, name: editor.text(at: place), color: color, height: 18)
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(theme.page)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .background(theme.page)
        .border(isFocused ? theme.accent : theme.line)
        .anchorPreference(key: FocusedBox.self, value: .bounds) { isFocused ? $0 : nil }
    }
}

/// Where the box with the cursor is, so the suggestions can open under it.
struct FocusedBox: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

struct SuggestionList: View {
    static let mostRows = 8

    @Environment(\.theme) private var theme
    @AppStorage(CategoryLook.settingName) private var look = CategoryLook.badges
    @ObservedObject var editor: RegisterEditor

    static func height(_ count: Int, _ theme: Theme) -> CGFloat { CGFloat(min(count, mostRows)) * rowHeight(theme) }
    private static func rowHeight(_ theme: Theme) -> CGFloat { theme.scaled(24) }

    /// "+ New Category" stays in view under the list, however long it is.
    private var scrolling: [(index: Int, suggestion: RegisterEditor.Suggestion)] {
        editor.suggestions.enumerated().filter { $0.element.value != .newCategory }.map { ($0.offset, $0.element) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(scrolling, id: \.suggestion.id) { line($0.suggestion, $0.index).id($0.index) }
                    }
                }
                .onChange(of: editor.highlighted) { if let index = editor.highlighted { scroll.scrollTo(index) } }
            }
            if let last = editor.suggestions.last, last.value == .newCategory {
                line(last, editor.suggestions.count - 1)
            }
        }
        .frame(height: Self.height(editor.suggestions.count, theme))
        .background(theme.page)
        .border(theme.accent)
    }

    private func line(_ suggestion: RegisterEditor.Suggestion, _ index: Int) -> some View {
        Group {
            if let category = suggestion.category {
                CategoryMark(look: look, name: suggestion.shown, color: category.color)
            } else {
                Text(suggestion.shown)
                    .font(theme.ledger)
                    .foregroundStyle(suggestion.value == .newCategory ? theme.accent : theme.text)
                    .lineLimit(1)
                    .accessibilityLabel(suggestion.spoken)
            }
        }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: Self.rowHeight(theme), maxHeight: Self.rowHeight(theme), alignment: .leading)
            .background(index == editor.highlighted ? theme.selection : theme.page)
            .contentShape(.rect)
            .onTapGesture { editor.choose(suggestion) }
            .accessibilityAddTraits(.isButton)
    }
}
