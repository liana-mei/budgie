import AppKit
import BudgieCore
import SwiftUI

/// Which theme to use, and each of its colors and fonts. The whole app shows every change at once.
struct ThemeControls: View {
    @Environment(\.theme) private var theme
    @ObservedObject var editor: ThemeEditor
    @FocusState private var isNaming: Bool

    var body: some View {
        LabeledContent("Theme") {
            ThemedPicker(name: "Theme", groups: themes, selection: Binding { editor.pick } set: { editor.choose($0) })
        }
        if let current = editor.current { name(current) }
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                Text("Colors")
                Spacer()
                ForEach(["Light", "Dark"], id: \.self) { Text($0).foregroundStyle(theme.quiet).frame(width: dotWidth) }
            }
            ForEach(ThemePart.allCases, id: \.self) { colors($0) }
        }
        ForEach(ThemeFont.allCases, id: \.self) { font($0) }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextButton("Open File…") { editor.chooseFile() }
                TextButton("Save File…") { editor.saveFile() }
                Spacer()
                if editor.current != nil {
                    TextButton("Duplicate") { editor.duplicate() }
                    TextButton("Delete…") { editor.isDeleting = true }
                }
            }
            if let problem = editor.fileProblem { Text(problem).foregroundStyle(theme.moneyOut) }
        }
        .confirmationDialog("Delete this theme?", isPresented: $editor.isDeleting) {
            Button("Delete", role: .destructive) { editor.delete() }
        } message: {
            Text("This can't be undone. A theme file you saved isn't affected.")
        }
        .onChange(of: editor.open) { closePicker() }
        .onDisappear { closePicker() }
    }

    private var dotWidth: CGFloat { theme.scaled(52) }

    /// The Mac's color window would otherwise stay behind, still changing the last color.
    private func closePicker() {
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() }
    }

    private var themes: [ThemedPicker<ThemePick>.Group] {
        let ready = ThemedPicker<ThemePick>.Group(name: "Ready-made", options: ThemeChoice.allCases.map { ($0.name, .ready($0)) })
        return editor.own.all.isEmpty ? [ready] : [ready, .init(name: "Yours", options: editor.own.all.map { ($0.name, .own($0.id)) })]
    }

    private func name(_ current: OwnTheme) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            LabeledContent("Name") {
                TextField("Name", text: Binding { editor.typedName ?? current.name } set: { if $0 != editor.typedName ?? current.name { editor.type(name: $0) } })
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .focused($isNaming)
                    .onChange(of: isNaming) { if !isNaming { editor.finishName() } }
                    .onSubmit { editor.finishName() }
                    .onExitCommand { editor.finishName() }
            }
            if let problem = editor.problem { Text(problem).foregroundStyle(theme.moneyOut) }
        }
    }

    private func colors(_ part: ThemePart) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 0) {
                Text(part.name)
                if let warning = part.warning(in: theme) { HoverNote(text: warning).padding(.leading, 6) }
                Spacer()
                dot(.init(part: part, isDark: false))
                dot(.init(part: part, isDark: true))
            }
            if let open = editor.open, open.part == part {
                ColorBox(name: name(open), hex: Binding { editor.hex(open) } set: { editor.set(open, $0) }).id(open.isDark)
            }
        }
    }

    private func name(_ dot: ThemeEditor.Dot) -> String { "\(dot.part.name), \(dot.isDark ? "dark" : "light")" }

    private func dot(_ dot: ThemeEditor.Dot) -> some View {
        Button { editor.toggle(dot) } label: {
            editor.hex(dot).swatch
                .overlay { Circle().strokeBorder(theme.quiet) }
                .frame(width: theme.scaled(18), height: theme.scaled(18))
                .padding(3)
                .overlay { if editor.open == dot { Circle().strokeBorder(theme.accent) } }
                .frame(width: dotWidth)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name(dot))
        .accessibilityValue(String(format: "#%06X", editor.hex(dot)))
        .accessibilityAddTraits(editor.open == dot ? .isSelected : [])
    }

    private func font(_ font: ThemeFont) -> some View {
        LabeledContent {
            ThemedPicker(name: "\(font.name) font", groups: fonts(font), selection: Binding { editor.shown[font] } set: { editor.set(font, $0) },
                         more: { .init(name: "On This Mac", options: (font == .ledger ? Theme.ledgerFamilies : Theme.families).map { ($0, .named($0)) }) })
        } label: {
            HStack(spacing: 6) {
                Text("\(font.name) font")
                if font == .ledger { HoverNote(text: "Only monospaced fonts are listed, so amounts line up.", isWarning: false) }
            }
        }
    }

    /// The font in use is always listed, so the closed dropdown can show it.
    private func fonts(_ font: ThemeFont) -> [ThemedPicker<Theme.Typeface>.Group] {
        var options = Theme.Typeface.systemChoices.filter { font.allows($0.face) }.map { (title: $0.name, value: $0.face) }
        let face = editor.shown[font]
        if case .named(let family) = face { options.append((Theme.isInstalled(family) ? family : "\(family) (not installed)", face)) }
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
                .frame(width: theme.ledgerWidth(8), height: theme.scaled(24))
                .border(theme.line)
                .onSubmit { typing.text = nil }
                .onExitCommand { typing.text = nil }
        }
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
