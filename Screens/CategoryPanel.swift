import BudgieCore
import SwiftUI

/// The right-hand panel for a new category, in the register and in Settings.
struct NewCategoryPanel: View {
    static let width: CGFloat = 310

    @Binding var form: CategoryForm
    let ledger: Ledger
    let ledgerUndo: UndoManager?
    let add: () -> Void
    let cancel: () -> Void

    var body: some View {
        PanelFrame(title: "New Category", problem: form.problem) {
            NameBox(text: form.name, ledgerUndo: ledgerUndo, focusRequest: 1, type: {
                form.name = $0
                form.problem = nil
            }, submit: add, cancel: cancel)
            PanelLine(title: "Type", note: "Income is money coming in, such as pay or interest. The type can't be changed later.") {
                ThemedPicker(name: "Type", groups: [.init(options: [("Spending", false), ("Income", true)])], selection: $form.isIncome)
            }
            PlacePicker(places: CategoryForm.places(isIncome: form.isIncome, in: ledger), parent: $form.parent)
            ColorPicks(color: $form.color, isInside: form.parent != nil)
            HStack {
                Spacer()
                TextButton("Cancel", action: cancel)
                TextButton("Add", action: add)
            }
        }
    }
}

/// The right-hand panel for a category that exists. Everything is saved as you change it.
struct EditCategoryPanel: View {
    @ObservedObject var editor: CategoryEditor
    let category: BudgetCategory
    let ledger: Ledger
    let ledgerUndo: UndoManager?

    var body: some View {
        PanelFrame(title: category.isArchived ? "Archived Category" : "Edit Category", problem: editor.problem) {
            NameBox(text: editor.name, ledgerUndo: ledgerUndo, focusRequest: editor.nameRequest, type: editor.type,
                    submit: { editor.saveName() }, cancel: editor.cancelTyping)
            if !category.isArchived {
                PlacePicker(places: CategoryForm.places(isIncome: category.kind == .income, for: category.id, in: ledger),
                            parent: Binding { category.parent } set: { editor.setParent($0) })
            }
            ColorPicks(color: Binding { category.color } set: { editor.setColor($0) }, isInside: category.parent != nil)
            HStack {
                if category.isArchived {
                    TextButton("Bring Back") { editor.bringBack(category.id) }
                } else {
                    TextButton("Move Up") { editor.move(category.id, by: -1) }.disabled(!editor.canMove(category.id, by: -1))
                    TextButton("Move Down") { editor.move(category.id, by: 1) }.disabled(!editor.canMove(category.id, by: 1))
                    Spacer()
                    TextButton("Archive") { editor.archive(category.id) }
                }
            }
        }
    }
}

private struct PanelFrame<Content: View>: View {
    @Environment(\.theme) private var theme
    let title: String
    let problem: String?
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(title).foregroundStyle(theme.quiet).accessibilityAddTraits(.isHeader)
                content
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(theme.moneyOut)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(theme.body)
            .foregroundStyle(theme.text)
            .padding()
        }
        .frame(width: NewCategoryPanel.width)
        .background(theme.page)
    }
}

/// A label above its control, because names and paths can be long.
private struct PanelLine<Content: View>: View {
    @Environment(\.theme) private var theme
    let title: String
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).foregroundStyle(theme.quiet)
                if let note { HoverNote(text: note, isWarning: false) }
            }
            content
        }
    }
}

private struct NameBox: View {
    @Environment(\.theme) private var theme
    let text: String
    let ledgerUndo: UndoManager?
    let focusRequest: Int?
    let type: (String) -> Void
    let submit: () -> Void
    let cancel: () -> Void

    var body: some View {
        PanelLine(title: "Name") {
            EntryField(name: "Name", text: text, ledgerUndo: ledgerUndo, focusRequest: focusRequest, onReady: { _ in }, onType: type, onFocus: {}) {
                switch $0 {
                case .submit: submit()
                case .cancel: cancel()
                default: return false
                }
                return true
            }
            .padding(.horizontal, 4)
            .frame(height: 24)
            .border(theme.line)
        }
    }
}

private struct PlacePicker: View {
    /// Nothing at the top, rather than an empty choice, because the dropdown needs a real value for each line.
    private enum Place: Hashable {
        case top
        case inside(RecordID<BudgetCategory>)
    }

    let places: [CategoryPlace]
    @Binding var parent: RecordID<BudgetCategory>?

    var body: some View {
        PanelLine(title: "Inside") {
            ThemedPicker(name: "Inside", groups: [.init(options: [("Nothing", Place.top)] + places.map { ($0.path, .inside($0.id)) })],
                         selection: Binding { parent.map(Place.inside) ?? .top } set: {
                if case .inside(let id) = $0 { parent = id } else { parent = nil }
            })
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ColorPicks: View {
    @Environment(\.theme) private var theme
    @Binding var color: CategoryColor?
    let isInside: Bool

    private static let columns = Array(repeating: GridItem(.fixed(28), spacing: 12), count: 6)

    var body: some View {
        PanelLine(title: "Dot color") {
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
                ForEach(CategoryColor.allCases, id: \.self) { swatch($0) }
            }
            Button { color = nil } label: {
                Label(isInside ? "Same as what it's inside" : "No color", systemImage: color == nil ? "checkmark.circle" : "circle")
                    .foregroundStyle(color == nil ? theme.accent : theme.quiet)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(color == nil ? .isSelected : [])
        }
    }

    private func swatch(_ choice: CategoryColor) -> some View {
        Button { color = choice } label: {
            Circle().fill(theme.category(choice)).frame(width: 20, height: 20)
                .padding(4)
                .overlay { if color == choice { Circle().strokeBorder(theme.accent) } }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.rawValue.capitalized)
        .accessibilityAddTraits(color == choice ? .isSelected : [])
    }
}

/// The colored dots beside a category's name.
struct CategoryDots: View {
    static let size: CGFloat = 8

    @Environment(\.theme) private var theme
    let colors: [CategoryColor]

    var body: some View {
        HStack(spacing: 3) {
            // More than a few would push the names out of the column.
            ForEach(colors.prefix(3), id: \.self) { Circle().fill(theme.category($0)).frame(width: Self.size, height: Self.size) }
        }
        // Keeps the names lined up when one has no color.
        .frame(minWidth: Self.size)
        .accessibilityHidden(true)
    }
}
