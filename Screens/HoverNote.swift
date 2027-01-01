import AppKit
import SwiftUI

/// A symbol that explains itself as soon as you point at it or click it.
/// Mac tooltips don't show inside the account forms, and are slow to appear elsewhere.
struct HoverNote: View {
    @Environment(\.theme) private var theme
    let text: String
    var isWarning = true

    var body: some View {
        Image(systemName: isWarning ? "exclamationmark.triangle" : "info.circle")
            .foregroundStyle(isWarning ? theme.moneyOut : theme.quiet)
            .accessibilityLabel(text)
            .padding(4)
            .overlay { HoverArea(text: text, theme: theme).accessibilityHidden(true) }
            .padding(-4)
    }
}

struct HoverArea: NSViewRepresentable {
    let text: String
    let theme: Theme

    func makeNSView(context: Context) -> Area { Area(self) }
    func updateNSView(_ area: Area, context: Context) { area.note = self }
    static func dismantleNSView(_ area: Area, coordinator: ()) { area.hide() }

    final class Area: NSView {
        var note: HoverArea
        private var popover: NSPopover?
        var isShowing: Bool { popover?.isShown == true }

        init(_ note: HoverArea) {
            self.note = note
            super.init(frame: .zero)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        }

        required init?(coder: NSCoder) { nil }

        /// Closing a form with the keyboard leaves the pointer where it was, so nothing else would close the note.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return hide() }
            NotificationCenter.default.addObserver(self, selector: #selector(windowLeft), name: NSWindow.didResignKeyNotification, object: window)
        }

        @objc private func windowLeft() { hide() }

        override func mouseEntered(with event: NSEvent) { show() }
        override func mouseExited(with event: NSEvent) { hide() }
        override func mouseDown(with event: NSEvent) { show() }

        private func show() {
            guard !isShowing, window != nil else { return }
            let popover = NSPopover()
            // Closes only when the pointer leaves, so it never takes a click meant for the form.
            popover.behavior = .applicationDefined
            popover.animates = false
            popover.contentViewController = NSHostingController(rootView: NoteText(text: note.text).environment(\.theme, note.theme))
            popover.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
            self.popover = popover
        }

        func hide() {
            popover?.close()
            popover = nil
        }
    }
}

private struct NoteText: View {
    @Environment(\.theme) private var theme
    let text: String

    var body: some View {
        Text(text)
            .font(theme.body)
            .foregroundStyle(theme.text)
            .frame(width: theme.scaled(300), alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .background(theme.page)
    }
}
