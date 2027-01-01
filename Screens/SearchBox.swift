import AppKit
import SwiftUI

/// The Mac's search box, placed by the app. The built-in one always keeps a wide gap between itself and the buttons beside it.
struct SearchBox: NSViewRepresentable {
    @Environment(\.theme) private var theme
    @Binding var text: String
    let prompt: String
    /// Set to put the cursor here. It is cleared once that is done.
    @Binding var wantsFocus: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let box = NSSearchField()
        box.delegate = context.coordinator
        box.target = context.coordinator
        // The button that clears it sends only this.
        box.action = #selector(Coordinator.changed(_:))
        box.sendsSearchStringImmediately = true
        return box
    }

    func updateNSView(_ box: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if box.stringValue != text { box.stringValue = text }
        box.placeholderString = prompt
        box.font = theme.bodyField
        guard wantsFocus else { return }
        // After this update, when a new box is in the window.
        DispatchQueue.main.async { [weak box] in
            guard wantsFocus, let box, let window = box.window else { return }
            window.makeFirstResponder(box)
            wantsFocus = false
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchBox

        init(_ parent: SearchBox) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let box = notification.object as? NSSearchField { changed(box) }
        }

        @objc func changed(_ box: NSSearchField) {
            if parent.text != box.stringValue { parent.text = box.stringValue }
        }
    }
}
