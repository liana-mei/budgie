import AppKit
import BudgieCore
import SwiftUI

/// The right-hand panel for one of your own themes. The whole app shows each change as you make it.
struct ThemePanel: View {
    @Environment(\.theme) private var theme
    @ObservedObject var editor: ThemeEditor
    let own: OwnTheme

    var body: some View {
        PanelFrame(title: "Edit Theme", problem: editor.problem, close: editor.close) {
            NameBox(text: editor.typedName ?? own.name, ledgerUndo: nil, focusRequest: nil, type: editor.type(name:), submit: editor.finishName, cancel: editor.finishName)
            HStack(spacing: 12) {
                ForEach(["Light", "Dark"], id: \.self) { Text($0).foregroundStyle(theme.quiet).frame(maxWidth: .infinity, alignment: .leading) }
            }
            ForEach(ThemePart.allCases, id: \.self) { colors($0) }
            ForEach(ThemeFont.allCases, id: \.self) { font($0) }
            VStack(alignment: .leading, spacing: 10) {
                TextButton("Save Theme File…") { editor.saveFile() }
                HStack {
                    TextButton("Duplicate") { editor.duplicate() }
                    TextButton("Delete…") { editor.isDeleting = true }
                }
            }
        }
        .confirmationDialog("Delete this theme?", isPresented: $editor.isDeleting) {
            Button("Delete", role: .destructive) { editor.delete() }
        } message: {
            Text("This can't be undone. A theme file you saved isn't affected.")
        }
        .onDisappear { if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() } }
    }

    private func colors(_ part: ThemePart) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(part.name)
                if let warning = part.warning(in: theme) { HoverNote(text: warning) }
            }
            HStack(spacing: 12) {
                ColorBox(name: "\(part.name), light", hex: Binding { own[part].light } set: { editor.set(part, .init(light: $0, dark: own[part].dark)) })
                ColorBox(name: "\(part.name), dark", hex: Binding { own[part].dark } set: { editor.set(part, .init(light: own[part].light, dark: $0)) })
            }
        }
    }

    private func font(_ font: ThemeFont) -> some View {
        let note = font == .ledger ? "Only monospaced fonts are listed, so amounts line up." : nil
        return PanelLine(title: "\(font.name) font", note: note) {
            ThemedPicker(name: "\(font.name) font", groups: groups(font), selection: Binding { own[font] } set: { editor.set(font, $0) },
                         more: { .init(name: "On This Mac", options: (font == .ledger ? Theme.ledgerFamilies : Theme.families).map { ($0, .named($0)) }) })
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The font in use is always listed, so the closed dropdown can show it.
    private func groups(_ font: ThemeFont) -> [ThemedPicker<Theme.Typeface>.Group] {
        var options = Theme.Typeface.systemChoices.filter { font.allows($0.face) }.map { (title: $0.name, value: $0.face) }
        if case .named(let family) = own[font] { options.append((Theme.isInstalled(family) ? family : "\(family) (not installed)", own[font])) }
        return [.init(options: options)]
    }
}

/// What is typed in a color's box until it is a whole code.
@MainActor
private final class HexTyping: ObservableObject {
    @Published var text: String?
}

/// The Mac's color picker with the color's hex code beside it.
private struct ColorBox: View {
    @Environment(\.theme) private var theme
    @StateObject private var typing = HexTyping()
    @FocusState private var isFocused: Bool
    let name: String
    @Binding var hex: UInt32

    var body: some View {
        HStack(spacing: 6) {
            ColorPicker(name, selection: Binding { hex } set: {
                typing.text = nil
                if $0 != hex { hex = $0 }
            }.asColor, supportsOpacity: false)
                .labelsHidden()
            TextField(name, text: Binding { typing.text ?? String(format: "#%06X", hex) } set: { type($0) })
                .labelsHidden()
                .textFieldStyle(.plain)
                .font(theme.ledger)
                .focused($isFocused)
                .padding(.horizontal, 4)
                .frame(height: theme.scaled(24))
                .border(theme.line)
                .onSubmit { typing.text = nil }
                .onExitCommand { typing.text = nil }
        }
        .frame(maxWidth: .infinity)
        // An unfinished code goes back to the color in use.
        .onChange(of: isFocused) { if !isFocused { typing.text = nil } }
    }

    private func type(_ text: String) {
        guard text != (typing.text ?? String(format: "#%06X", hex)) else { return }
        typing.text = text
        let code = text.trimmingCharacters(in: .whitespaces).drop { $0 == "#" }
        if code.count == 6, let new = CategoryColor(hex: String(code))?.hex { hex = new }
    }
}
