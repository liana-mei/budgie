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
    private static let archiveHelp = """
        It can't be used for new transactions, and everything inside it is archived too.

        Old transactions keep it. You can unarchive it at any time.
        """

    @ObservedObject var editor: CategoryEditor
    let category: BudgetCategory
    let ledger: Ledger
    let ledgerUndo: UndoManager?

    var body: some View {
        PanelFrame(title: category.isArchived ? "Archived Category" : "Edit Category", problem: editor.problem) {
            NameBox(text: editor.name, ledgerUndo: ledgerUndo, focusRequest: editor.nameRequest, type: editor.type,
                    submit: { editor.saveName() }, cancel: editor.cancelTyping)
            PanelLine(title: "Type") { Text(CategoryForm.typeName(category)) }
            if !category.isArchived {
                PlacePicker(places: CategoryForm.places(isIncome: category.kind == .income, for: category.id, in: ledger),
                            parent: Binding { category.parent } set: { editor.setParent($0) })
            }
            ColorPicks(color: Binding { category.color } set: { editor.setColor($0) }, isInside: category.parent != nil)
            UseLines(use: ledger.use(of: category.id))
            if category.isArchived {
                HStack {
                    TextButton("Unarchive") { editor.unarchive(category.id) }
                    HoverNote(text: "It can be used for new transactions again. Its parent categories and everything inside it are unarchived too.", isWarning: false)
                }
            } else {
                HStack {
                    TextButton("Move Up") { editor.move(category.id, by: -1) }.disabled(!editor.canMove(category.id, by: -1))
                    TextButton("Move Down") { editor.move(category.id, by: 1) }.disabled(!editor.canMove(category.id, by: 1))
                }
                HStack {
                    TextButton("Archive") { editor.archive(category.id) }
                    HoverNote(text: Self.archiveHelp, isWarning: false)
                }
            }
        }
    }
}

struct PanelFrame<Content: View>: View {
    @Environment(\.theme) private var theme
    let title: String
    let problem: String?
    /// Adds a button that closes it, for panels with nothing to save or cancel.
    var close: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(title).foregroundStyle(theme.quiet).accessibilityAddTraits(.isHeader)
                    if let close {
                        Spacer()
                        Button("Close", systemImage: "xmark", action: close).labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(theme.quiet)
                    }
                }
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
struct PanelLine<Content: View>: View {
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

private struct UseLines: View {
    @Environment(\.theme) private var theme
    @AppStorage(DateStyle.settingName) private var dates = DateStyle()
    let use: CategoryUse

    var body: some View {
        PanelLine(title: "Use") {
            line("Transactions", use.transactions.formatted())
            if let earliest = use.earliest, let latest = use.latest {
                line("Earliest", dates.text(earliest))
                line("Most recent", dates.text(latest))
            }
        }
    }

    private func line(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(value).font(theme.ledger)
        }
        .accessibilityElement(children: .combine)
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
        PanelLine(title: "Parent Category") {
            ThemedPicker(name: "Parent Category", groups: [.init(options: [("None", Place.top)] + places.map { ($0.path, .inside($0.id)) })],
                         selection: Binding { parent.map(Place.inside) ?? .top } set: {
                if case .inside(let id) = $0 { parent = id } else { parent = nil }
            })
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ColorPicks: View {
    @Environment(\.theme) private var theme
    @AppStorage(CategoryLook.settingName) private var look = CategoryLook.badges
    @AppStorage(CategoryPalette.settingName) private var palette = CategoryPalette()
    @Binding var color: CategoryColor?
    let isInside: Bool

    private static let columns = [GridItem(.adaptive(minimum: 28, maximum: 28), spacing: 12)]

    /// A color that has left the list still shows while the category has it.
    private var choices: [CategoryColor] { palette.choices + (color.map { palette.choices.contains($0) || $0 == .blank ? [] : [$0] } ?? []) }

    var body: some View {
        PanelLine(title: look == .badges ? "Badge color" : "Dot color") {
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
                noColor
                ForEach(choices, id: \.self) { swatch($0) }
            }
            if isInside {
                Button { color = nil } label: {
                    Label("Inherit parent color", systemImage: color == nil ? "checkmark.circle" : "circle")
                        .foregroundStyle(color == nil ? theme.accent : theme.quiet)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(color == nil ? .isSelected : [])
            }
        }
    }

    /// At the top there is no parent to inherit from, so nothing chosen looks the same. Choosing it still counts if the category moves later.
    private var noColor: some View {
        circle("No color", isChosen: color == .blank || (color == nil && !isInside)) { color = .blank } content: {
            Circle().strokeBorder(theme.quiet)
                .overlay { Rectangle().fill(theme.quiet).frame(height: 1).padding(.horizontal, 1).rotationEffect(.degrees(-45)) }
        }
    }

    private func swatch(_ choice: CategoryColor) -> some View {
        circle(choice.hex == nil ? choice.rawValue.capitalized : choice.rawValue, isChosen: color == choice) { color = choice } content: {
            Circle().fill(theme.category(choice)).overlay { if choice.hex != nil { Circle().strokeBorder(theme.line) } }
        }
    }

    private func circle(_ name: String, isChosen: Bool, choose: @escaping () -> Void, @ViewBuilder content: () -> some View) -> some View {
        let shape = content()
        return Button(action: choose) {
            shape.frame(width: 20, height: 20)
                .padding(4)
                .overlay { if isChosen { Circle().strokeBorder(theme.accent) } }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
