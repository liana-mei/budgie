import BudgieCore
import SwiftUI

/// Every category, with the one you pick open on the right.
struct CategoriesScreen: View {
    @Environment(\.theme) private var theme
    @ObservedObject var editor: CategoryEditor
    let ledger: Ledger
    let ledgerUndo: UndoManager?
    let back: () -> Void

    var body: some View {
        let places = ledger.categoryTree()
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Categories").font(theme.title).foregroundStyle(theme.text).accessibilityAddTraits(.isHeader)
                    Spacer()
                    TextButton("Settings", action: back)
                    TextButton("New Category") { editor.beginNew() }
                }
                .padding()
                Divider()
                list(places)
            }
            if editor.new != nil {
                Divider()
                NewCategoryPanel(form: Binding { editor.new ?? CategoryForm() } set: { if editor.new != nil { editor.new = $0 } }, ledger: ledger,
                                 ledgerUndo: ledgerUndo, add: editor.addNew, cancel: { editor.new = nil })
            } else if let category = editor.category {
                Divider()
                EditCategoryPanel(editor: editor, category: category, ledger: ledger, ledgerUndo: ledgerUndo).id(category.id)
            }
        }
        .background(theme.page)
        .navigationTitle("Categories")
        .toolbar(removing: .title)
        .confirmationDialog("Archive this category?", isPresented: Binding { editor.archiving != nil } set: { if !$0 { editor.archiving = nil } },
                            presenting: editor.archiving) { _ in
            Button("Archive All") { editor.confirmArchive() }
        } message: { id in
            let count = editor.count(inside: id)
            Text("\(count == 1 ? "The category" : "The \(count) categories") inside it will be archived too. Old transactions keep their categories.")
        }
    }

    private func list(_ places: [CategoryPlace]) -> some View {
        let rows = CategoryRows(places)
        return ScrollViewReader { scroll in
            GeometryReader { space in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows.groups, id: \.title) { group in
                            heading(group.title)
                            ForEach(group.places) { CategoryRow(editor: editor, place: $0) }
                        }
                    }
                    .gesture(dragging(rows, width: space.size.width))
                    .padding(.bottom)
                }
            }
            .onChange(of: editor.selected) { if let id = editor.selected { scroll.scrollTo(id) } }
            .onChange(of: editor.spot) {
                // Brings the rows on either side into view, so a drag can go past the edge.
                let order = rows.order.map(\.id)
                guard let id = editor.spot?.target, let index = order.firstIndex(of: id) else { return }
                for near in [index - 1, index + 1] where order.indices.contains(near) { scroll.scrollTo(order[near]) }
            }
        }
        .background { ListKeys(focusRequest: editor.listRequest, onCommand: editor.listCommand) }
        .overlay { if places.isEmpty { ContentUnavailableView("No Categories Yet", systemImage: "tag") } }
    }

    /// Measured from the top of the list, however far it is scrolled.
    /// Follows the pointer itself instead of using the Mac's drag and drop, so nothing dragged from another app can land here.
    private func dragging(_ rows: CategoryRows, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .local)
            .onChanged { drag in
                editor.drag(from: drag.startLocation, to: drag.location, width: width, in: rows)
            }
            .onEnded { _ in editor.drop() }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .textCase(.uppercase)
            .font(theme.body)
            .foregroundStyle(theme.accent)
            .padding(.horizontal)
            .padding(.bottom, 6)
            .frame(height: CategoryRows.headingHeight, alignment: .bottom)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct CategoryRow: View {
    @Environment(\.theme) private var theme
    @ObservedObject var editor: CategoryEditor
    let place: CategoryPlace

    private var id: RecordID<BudgetCategory> { place.id }
    private var isArchived: Bool { place.category.isArchived }

    var body: some View {
        HStack(spacing: 8) {
            CategoryDots(colors: place.color.map { [$0] } ?? [])
            Text(isArchived ? place.path : place.category.name)
                .font(theme.ledger)
                .foregroundStyle(isArchived ? theme.quiet : theme.text)
                .lineLimit(1)
                .help(place.path)
            Spacer()
        }
        .padding(.leading, isArchived ? 0 : CGFloat(place.depth) * 22)
        .padding(.horizontal)
        .frame(height: CategoryRows.rowHeight)
        .background(editor.selected == id ? theme.selection : theme.page)
        .overlay { if editor.spot == .inside(id) { Rectangle().strokeBorder(theme.accent) } }
        .overlay(alignment: .top) { if editor.spot == .before(id) { line } }
        .overlay(alignment: .bottom) { if editor.spot == .after(id) { line } }
        .contentShape(.rect)
        .onTapGesture { editor.select(id) }
        .contextMenu {
            if isArchived {
                Button("Bring Back") { editor.bringBack(id) }
            } else {
                Button("Move Up") { editor.move(id, by: -1) }.disabled(!editor.canMove(id, by: -1))
                Button("Move Down") { editor.move(id, by: 1) }.disabled(!editor.canMove(id, by: 1))
                Button("Archive") { editor.archive(id) }
            }
        }
        .opacity(editor.dragged == id ? 0.5 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(place.path)
        .accessibilityAddTraits(editor.selected == id ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { editor.select(id) }
    }

    /// Starts where the category's name will.
    private var line: some View {
        Rectangle().fill(theme.accent).frame(height: 2).padding(.leading, CGFloat(place.depth + (editor.isFirstInside(id) ? 1 : 0)) * 22 + 16)
    }
}
