import AppKit
import SwiftUI

/// A text box that hands Tab, Return, Escape and the arrows to the register instead of acting on them itself.
struct EntryField: NSViewRepresentable {
    @Environment(\.theme) private var theme
    let name: String
    let text: String
    var isTrailing = false
    /// Command-Z takes back typing first, then saved changes.
    let ledgerUndo: UndoManager?
    /// A new number each time the register wants the cursor here. Nil when it doesn't.
    let focusRequest: Int?
    /// Hands over a way to put the cursor here at once, so fast typing never lands in the box before.
    let onReady: (@escaping @MainActor (String) -> Bool) -> Void
    let onType: (String) -> Void
    let onFocus: () -> Void
    let onCommand: (RegisterEditor.Command) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Box {
        let box = Box()
        box.isBordered = false
        box.drawsBackground = false
        box.focusRingType = .none
        box.usesSingleLineMode = true
        box.cell?.isScrollable = true
        box.delegate = context.coordinator
        return box
    }

    func updateNSView(_ box: Box, context: Context) {
        context.coordinator.parent = self
        box.show(text)
        box.typing.ledgerUndo = ledgerUndo
        box.font = theme.ledgerField
        box.textColor = theme.fieldText
        box.alignment = isTrailing ? .right : .left
        box.setAccessibilityLabel(name)
        box.onFocus = onFocus
        box.take(focusRequest)
        onReady { [weak box] text in box?.focusNow(showing: text) ?? false }
    }

    final class Box: NSTextField {
        var onFocus: () -> Void = {}
        private var wanted: Int?
        private var done: Int?
        private var isMovingItself = false
        fileprivate let typing = TypingEditor()

        override class var cellClass: AnyClass? {
            get { Cell.self }
            set {}
        }

        func show(_ text: String) {
            guard stringValue != text else { return }
            stringValue = text
            typing.own.removeAllActions()
        }

        func focusNow(showing text: String) -> Bool {
            guard let window else { return false }
            show(text)
            isMovingItself = true
            defer { isMovingItself = false }
            // Tab can reach a box that is scrolled out of sight.
            // One wider than the window shows its start, where typing begins.
            var start = bounds
            // Room for what comes before the date, so its box brings the register all the way back.
            let margin = RegisterColumnWidths.start + 8
            if let scroll = enclosingScrollView { start.size.width = min(start.width, scroll.contentSize.width - scroll.contentInsets.left - scroll.contentInsets.right - margin * 2) }
            scrollToVisible(start.insetBy(dx: -margin, dy: 0))
            return currentEditor() != nil || window.makeFirstResponder(self)
        }

        func take(_ request: Int?) {
            wanted = request
            guard request != nil, request != done else { return }
            // After SwiftUI finishes this update. A new row's boxes aren't in the window before then.
            DispatchQueue.main.async { [weak self] in self?.focusIfWanted() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            focusIfWanted()
        }

        private func focusIfWanted() {
            guard window != nil, let wanted, wanted != done else { return }
            done = wanted
            _ = focusNow(showing: stringValue)
        }

        override func becomeFirstResponder() -> Bool {
            typing.own.removeAllActions()
            guard super.becomeFirstResponder() else { return false }
            // Only a click is news. The register already knows about the moves it asked for.
            if !isMovingItself { onFocus() }
            return true
        }
    }

    private final class Cell: NSTextFieldCell {
        override func fieldEditor(for controlView: NSView) -> NSTextView? { (controlView as? Box)?.typing }
    }

    /// Keeps typing out of the ledger's undo list, so the two can't get mixed up.
    fileprivate final class TypingEditor: NSTextView {
        let own = UndoManager()
        weak var ledgerUndo: UndoManager?

        convenience init() {
            self.init(frame: .zero)
            isFieldEditor = true
            allowsUndo = true
            // Payee names are often unusual words, so nothing may change them.
            isAutomaticSpellingCorrectionEnabled = false
            isAutomaticTextReplacementEnabled = false
            isAutomaticQuoteSubstitutionEnabled = false
            isAutomaticDashSubstitutionEnabled = false
        }

        override var undoManager: UndoManager? { own }

        @objc func undo(_ sender: Any?) {
            guard own.canUndo else { return ledgerUndo?.undo() ?? () }
            own.undo()
            // macOS doesn't tell the box about this change, so the row would keep the old text.
            didChangeText()
        }

        @objc func redo(_ sender: Any?) {
            guard own.canRedo else { return ledgerUndo?.redo() ?? () }
            own.redo()
            didChangeText()
        }

        override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            let isUndo = item.action == #selector(undo(_:))
            guard isUndo || item.action == #selector(redo(_:)) else { return super.validateUserInterfaceItem(item) }
            let manager = (isUndo ? own.canUndo : own.canRedo) ? own : ledgerUndo
            if let menuItem = item as? NSMenuItem, let manager {
                menuItem.title = isUndo ? manager.undoMenuItemTitle : manager.redoMenuItemTitle
            }
            return (isUndo ? manager?.canUndo : manager?.canRedo) ?? false
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: EntryField

        init(_ parent: EntryField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let box = notification.object as? NSTextField { parent.onType(box.stringValue) }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            RegisterEditor.Command(selector).map { $0 == .delete ? false : parent.onCommand($0) } ?? false
        }
    }
}

/// Lets the list take arrows, Return and Delete when no row is open.
struct ListKeys: NSViewRepresentable {
    let focusRequest: Int?
    /// Hands over a way to take the keys at once, so none are lost while a row closes.
    var onReady: (@escaping @MainActor () -> Void) -> Void = { _ in }
    let onCommand: (RegisterEditor.Command) -> Bool

    func makeNSView(context: Context) -> Catcher { Catcher() }

    func updateNSView(_ catcher: Catcher, context: Context) {
        catcher.onCommand = onCommand
        onReady { [weak catcher] in _ = catcher.map { $0.window?.makeFirstResponder($0) } }
        guard let focusRequest, focusRequest != catcher.done else { return }
        catcher.done = focusRequest
        DispatchQueue.main.async { [weak catcher] in _ = catcher.map { $0.window?.makeFirstResponder($0) } }
    }

    final class Catcher: NSView {
        var onCommand: (RegisterEditor.Command) -> Bool = { _ in false }
        var done: Int?

        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }
        /// Typing a letter here does nothing.
        override func insertText(_ insertString: Any) {}

        override func doCommand(by selector: Selector) {
            guard let command = RegisterEditor.Command(selector), onCommand(command) else {
                nextResponder?.doCommand(by: selector)
                return
            }
        }
    }
}

private extension RegisterEditor.Command {
    init?(_ selector: Selector) {
        switch selector {
        case #selector(NSResponder.insertTab(_:)): self = .next
        case #selector(NSResponder.insertBacktab(_:)): self = .previous
        case #selector(NSResponder.moveUp(_:)): self = .up
        case #selector(NSResponder.moveDown(_:)): self = .down
        case #selector(NSResponder.insertNewline(_:)): self = .submit
        case #selector(NSResponder.cancelOperation(_:)): self = .cancel
        case #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteForward(_:)): self = .delete
        default: return nil
        }
    }
}
