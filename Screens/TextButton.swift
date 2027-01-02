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

/// One of a few choices side by side. The chosen one is underlined.
struct TabButton: View {
    @Environment(\.theme) private var theme
    let name: String
    let isChosen: Bool
    let action: () -> Void

    init(_ name: String, isChosen: Bool, action: @escaping () -> Void) {
        self.name = name
        self.isChosen = isChosen
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(name)
                .font(theme.body)
                .foregroundStyle(isChosen ? theme.accent : theme.quiet)
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { if isChosen { Rectangle().fill(theme.accent).frame(height: 2) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
