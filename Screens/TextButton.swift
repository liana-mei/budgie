import SwiftUI

/// A button in the app's own font. A plain one always uses the Mac's.
struct TextButton: View {
    @Environment(\.theme) private var theme
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) { Text(title).font(theme.body) }
    }
}
