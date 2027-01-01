import AppKit
import SwiftUI

/// A dropdown in the app's own font. SwiftUI's Picker always opens its list in the Mac's font.
struct ThemedPicker<Value: Hashable>: NSViewRepresentable {
    struct Group {
        var name: String?
        let options: [(title: String, value: Value)]
    }

    @Environment(\.theme) private var theme
    let name: String
    let groups: [Group]
    @Binding var selection: Value
    /// A long list that is only put together when the dropdown is opened.
    var more: (() -> Group)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton()
        button.isBordered = false
        button.target = context.coordinator
        button.action = #selector(Coordinator.chose(_:))
        button.setContentHuggingPriority(.required, for: .horizontal)
        // A long choice is cut short instead of widening everything around it.
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        button.setAccessibilityLabel(name)
        let groups = groups + (context.coordinator.extra.map { [$0] } ?? [])
        let titles = groups.flatMap { [$0.name ?? ""] + $0.options.map(\.title) }, values = groups.flatMap { $0.options.map(\.value) }
        // Replacing an open list would lose the click on it.
        if context.coordinator.titles != titles || context.coordinator.values != values || button.font != theme.bodyField {
            context.coordinator.titles = titles
            context.coordinator.values = values
            button.font = theme.bodyField
            button.menu = menu(groups)
            button.menu?.delegate = context.coordinator
        }
        // Nothing is shown for a choice that isn't in the list.
        button.select(context.coordinator.values.firstIndex(of: selection).flatMap { button.menu?.item(withTag: $0 + 1) })
    }

    private func menu(_ groups: [Group]) -> NSMenu {
        let menu = NSMenu()
        add(groups, to: menu, after: 0)
        return menu
    }

    private func add(_ groups: [Group], to menu: NSMenu, after last: Int) {
        var count = last
        for group in groups {
            if let name = group.name {
                let header = NSMenuItem.sectionHeader(title: name)
                header.attributedTitle = styled(name)
                menu.addItem(header)
            }
            for option in group.options {
                let item = NSMenuItem(title: option.title, action: nil, keyEquivalent: "")
                item.attributedTitle = styled(option.title)
                // Counted from 1, because headings have 0.
                count += 1
                item.tag = count
                menu.addItem(item)
            }
        }
    }

    private func styled(_ text: String) -> NSAttributedString { NSAttributedString(string: text, attributes: [.font: theme.bodyField]) }

    @MainActor
    final class Coordinator: NSObject, NSMenuDelegate {
        var parent: ThemedPicker
        var titles: [String] = []
        var values: [Value] = []
        fileprivate var extra: Group?

        init(_ parent: ThemedPicker) { self.parent = parent }

        func menuNeedsUpdate(_ menu: NSMenu) {
            guard extra == nil, let new = parent.more?() else { return }
            parent.add([new], to: menu, after: values.count)
            extra = new
            titles += [new.name ?? ""] + new.options.map(\.title)
            values += new.options.map(\.value)
        }

        @objc func chose(_ button: NSPopUpButton) {
            if let tag = button.selectedItem?.tag, values.indices.contains(tag - 1) { parent.selection = values[tag - 1] }
        }
    }
}
