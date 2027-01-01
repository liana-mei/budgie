import BudgieCore
import SwiftUI

/// The Categories tab in Settings: every category, with the one you pick open on the right.
struct CategoriesScreen: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @AppStorage(CategoryLook.settingName) private var look = CategoryLook.badges
    /// Turns itself off when a drag ends, even one macOS cancels.
    @GestureState private var isDragging = false
    @ObservedObject var editor: CategoryEditor
    let ledger: Ledger
    let ledgerUndo: UndoManager?

    var body: some View {
        let places = ledger.categoryTree()
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer()
                    TextButton("New Category") { editor.beginNew() }
                }
                .padding([.horizontal, .top])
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
        .onChange(of: isDragging) {
            // A moment later, so an ordinary release can drop it first.
            if !isDragging { DispatchQueue.main.async { if !self.isDragging { editor.stopDragging() } } }
        }
        .onDisappear { editor.stopDragging() }
        .confirmationDialog("Archive this category?", isPresented: Binding { editor.archiving != nil } set: { if !$0 { editor.archiving = nil } },
                            presenting: editor.archiving) { _ in
            Button("Archive All") { editor.confirmArchive() }
        } message: { id in
            let count = editor.count(inside: id)
            Text("\(count == 1 ? "The category" : "The \(count) categories") inside it will be archived too. Old transactions keep their categories.")
        }
    }

    private func list(_ places: [CategoryPlace]) -> some View {
        let rows = CategoryRows(places, scale: theme.scale)
        return ScrollViewReader { scroll in
            GeometryReader { space in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // One list, not one for each heading. A row that moved to another list would keep its old look.
                        ForEach(rows.lines) { line in
                            switch line {
                            case .heading(let title): heading(title, rows.headingHeight)
                            case .category(let place): CategoryRow(editor: editor, place: place, look: look)
                            }
                        }
                    }
                    .animation(movement, value: rows.order.map(\.id))
                    .gesture(dragging(rows, width: space.size.width))
                    .onGeometryChange(for: Double.self) { $0.frame(in: .named(Self.visible)).minY } action: { editor.lifted.listTop = $0 }
                    .padding(.bottom)
                }
                .coordinateSpace(.named(Self.visible))
                .overlay(alignment: .topLeading) { lifted(places) }
                .clipped()
            }
            .onChange(of: editor.selected) { if let id = editor.selected { scroll.scrollTo(CategoryRows.Line.ID.category(id)) } }
            .onChange(of: editor.spot) {
                // Brings the rows on either side into view, so a drag can go past the edge.
                let order = rows.order.map(\.id)
                guard let id = editor.spot?.target, let index = order.firstIndex(of: id) else { return }
                for near in [index - 1, index + 1] where order.indices.contains(near) { scroll.scrollTo(CategoryRows.Line.ID.category(order[near])) }
            }
        }
        .background { ListKeys(focusRequest: editor.listRequest, onCommand: editor.listCommand) }
        .overlay { if places.isEmpty { ContentUnavailableView("No Categories Yet", systemImage: "tag") } }
    }

    private static let visible = "visible"

    private var movement: Animation? { reducesMotion ? nil : .snappy(duration: 0.22) }

    /// A copy of the row that rises off the list and follows the pointer.
    private func lifted(_ places: [CategoryPlace]) -> some View {
        ZStack(alignment: .topLeading) {
            if let place = places.first(where: { $0.id == editor.dragged }) {
                LiftedCategory(position: editor.lifted, place: place, look: look)
                    .transition(reducesMotion ? .identity : .scale(scale: 0.96).combined(with: .opacity))
            }
        }
        .animation(movement, value: editor.dragged)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Follows the pointer itself instead of using the Mac's drag and drop, so nothing dragged from another app can land here.
    private func dragging(_ rows: CategoryRows, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.visible))
            .onChanged { drag in
                editor.drag(from: drag.startLocation, to: drag.location, width: width, in: rows)
            }
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onEnded { _ in editor.drop() }
    }

    private func heading(_ title: String, _ height: Double) -> some View {
        Text(title)
            .textCase(.uppercase)
            .font(theme.body)
            .foregroundStyle(theme.accent)
            .padding(.horizontal)
            .padding(.bottom, 6)
            .frame(height: height, alignment: .bottom)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A row's handle and name, in the list and while it is dragged.
private struct CategoryRowContent: View {
    static let handleWidth: CGFloat = 14

    @Environment(\.theme) private var theme
    let place: CategoryPlace
    let look: CategoryLook
    /// The handle is in use. The list's own copy stays behind, faded.
    let isDragged: Bool
    var isLifted = false

    private var isArchived: Bool { place.category.isArchived }

    var body: some View {
        HStack(spacing: 10) {
            DragHandle(isDragged: isDragged).frame(width: Self.handleWidth).opacity(isArchived ? 0 : 1)
            CategoryMark(look: look, name: isArchived ? place.path : place.category.name, color: place.color, isQuiet: isArchived)
                .help(place.path)
                .padding(.leading, isArchived || isLifted ? 0 : CGFloat(place.depth) * 22)
        }
        .padding(.horizontal)
        .frame(height: theme.scaled(28))
    }

    /// Where a name at this depth starts.
    static func indent(_ depth: Int) -> CGFloat { 16 + handleWidth + 10 + CGFloat(depth) * 22 }
}

/// Two lines with an arrow above and below.
private struct DragHandle: View {
    @Environment(\.theme) private var theme
    let isDragged: Bool

    var body: some View {
        Path { path in
            path.addLines([CGPoint(x: 4, y: 4), CGPoint(x: 7, y: 1), CGPoint(x: 10, y: 4)])
            path.move(to: CGPoint(x: 1, y: 7.5))
            path.addLine(to: CGPoint(x: 13, y: 7.5))
            path.move(to: CGPoint(x: 1, y: 10.5))
            path.addLine(to: CGPoint(x: 13, y: 10.5))
            path.addLines([CGPoint(x: 4, y: 14), CGPoint(x: 7, y: 17), CGPoint(x: 10, y: 14)])
        }
        .strokedPath(StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        .fill(isDragged ? theme.accent : theme.quiet)
        .frame(width: 14, height: 18)
        .contentShape(.rect)
        .pointerStyle(isDragged ? .grabActive : .grabIdle)
        .accessibilityHidden(true)
    }
}

private struct LiftedCategory: View {
    @Environment(\.theme) private var theme
    @ObservedObject var position: LiftedRow
    let place: CategoryPlace
    let look: CategoryLook

    var body: some View {
        CategoryRowContent(place: place, look: look, isDragged: true, isLifted: true)
            // Only as wide as its name, so the line showing where it will land stays in sight.
            .fixedSize()
            .background { RoundedRectangle(cornerRadius: 6).fill(theme.page) }
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(theme.accent) }
            .raised()
            .scaleEffect(1.06, anchor: .leading)
            .offset(x: 6 + CGFloat(place.depth) * 22 + position.place.x, y: position.place.y)
    }
}

private struct CategoryRow: View {
    @Environment(\.theme) private var theme
    @ObservedObject var editor: CategoryEditor
    let place: CategoryPlace
    let look: CategoryLook

    private var id: RecordID<BudgetCategory> { place.id }
    private var isArchived: Bool { place.category.isArchived }

    var body: some View {
        HStack(spacing: 0) {
            CategoryRowContent(place: place, look: look, isDragged: editor.dragged == id)
                .frame(maxWidth: .infinity, alignment: .leading)
            // The ones in use have it as their heading.
            if isArchived {
                Text(CategoryForm.typeName(place.category)).font(theme.body).foregroundStyle(theme.quiet).padding(.trailing)
            }
        }
        .background(editor.selected == id ? theme.selection : theme.page)
        .overlay { if editor.spot == .inside(id) { Rectangle().strokeBorder(theme.accent) } }
        .overlay(alignment: .top) { if editor.spot == .before(id) { line } }
        .overlay(alignment: .bottom) { if editor.spot == .after(id) { line } }
        .contentShape(.rect)
        .onTapGesture { editor.select(id) }
        .contextMenu {
            if isArchived {
                Button("Unarchive") { editor.unarchive(id) }
            } else {
                Button("Move Up") { editor.move(id, by: -1) }.disabled(!editor.canMove(id, by: -1))
                Button("Move Down") { editor.move(id, by: 1) }.disabled(!editor.canMove(id, by: 1))
                Button("Archive") { editor.archive(id) }
            }
        }
        .opacity(editor.dragged == id ? 0.35 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isArchived ? "\(place.path), \(CategoryForm.typeName(place.category))" : place.path)
        .accessibilityAddTraits(editor.selected == id ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { editor.select(id) }
    }

    /// Starts where the category's name will.
    private var line: some View {
        Rectangle().fill(theme.accent).frame(height: 2).padding(.leading, CategoryRowContent.indent(place.depth + (editor.isFirstInside(id) ? 1 : 0)))
    }
}
