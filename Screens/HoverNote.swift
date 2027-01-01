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
        /// Not the Mac's own popover, which could open far from the icon.
        private(set) var panel: NSPanel?
        var isShowing: Bool { panel != nil }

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
            guard !isShowing, let window else { return }
            let text = NSHostingView(rootView: NoteText(text: note.text).environment(\.theme, note.theme))
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            // Never takes a click meant for the form.
            panel.ignoresMouseEvents = true
            panel.appearance = window.effectiveAppearance
            panel.contentView = text
            let icon = window.convertToScreen(convert(bounds, to: nil))
            panel.setFrame(Self.place(text.fittingSize, by: icon, in: window.screen?.visibleFrame), display: true)
            window.addChildWindow(panel, ordered: .above)
            self.panel = panel
        }

        /// Just above the icon, or just below it if there is no room, and never off the sides of the screen.
        static func place(_ size: CGSize, by icon: CGRect, in screen: CGRect?) -> CGRect {
            let gap = 2.0
            var place = CGRect(x: icon.midX - size.width / 2, y: icon.maxY + gap, width: size.width, height: size.height)
            guard let screen else { return place }
            if place.maxY > screen.maxY { place.origin.y = icon.minY - gap - size.height }
            place.origin.x = max(screen.minX, min(place.minX, screen.maxX - size.width))
            return place
        }

        func hide() {
            guard let panel else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            self.panel = nil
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
            .clipShape(.rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line) }
    }
}
