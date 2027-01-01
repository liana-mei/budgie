import AppKit
import BudgieCore
import SwiftUI

/// Light, dark, or whatever the Mac is using. Kept in the app's own settings, not in the ledger.
enum ThemeMode: String, CaseIterable {
    case match, light, dark

    static let settingName = "themeMode"

    var name: String {
        switch self {
        case .match: "Match Mac"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// For the whole app, so its menus and file windows match too.
    @MainActor
    func apply() {
        let new: NSAppearance.Name? = switch self {
        case .match: nil
        case .light: .aqua
        case .dark: .darkAqua
        }
        NSApplication.shared.appearance = new.flatMap(NSAppearance.init)
    }
}

enum TextSize: Int, CaseIterable {
    case small = 12, standard = 13, large = 15, extraLarge = 17

    static let settingName = "textSize"

    var name: String {
        switch self {
        case .small: "Small"
        case .standard: "Standard"
        case .large: "Large"
        case .extraLarge: "Extra large"
        }
    }
}

/// The ready-made themes. Most are based on popular ones for Obsidian and VS Code.
enum ThemeChoice: String, CaseIterable, Identifiable {
    case grey, catppuccin, solarized, gruvbox, nord, rosePine, tokyoNight, highContrast

    var id: Self { self }
    var name: String {
        switch self {
        case .grey: "Grey"
        case .catppuccin: "Catppuccin"
        case .solarized: "Solarized"
        case .gruvbox: "Gruvbox"
        case .nord: "Nord"
        case .rosePine: "Rosé Pine"
        case .tokyoNight: "Tokyo Night"
        case .highContrast: "High Contrast"
        }
    }

    private static let all = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.made) })

    func theme(_ size: TextSize = .standard) -> Theme {
        var theme = Self.all[self] ?? Theme()
        theme.baseSize = CGFloat(size.rawValue)
        return theme
    }

    private var made: Theme {
        typealias Shade = Theme.Shade
        var theme = Theme()
        switch self {
        case .grey: break
        case .catppuccin:
            theme.pageShade = Shade(light: 0xEFF1F5, dark: 0x1E1E2E)
            theme.sidebarShade = Shade(light: 0xE6E9EF, dark: 0x181825)
            theme.bannerShade = Shade(light: 0xDCE0E8, dark: 0x313244)
            theme.selectionShade = Shade(light: 0xDFDDF3, dark: 0x3A3550)
            theme.lineShade = Shade(light: 0xBCC0CC, dark: 0x45475A)
            theme.textShade = Shade(light: 0x4C4F69, dark: 0xCDD6F4)
            theme.quietShade = Shade(light: 0x6C6F85, dark: 0xA6ADC8)
            theme.accentShade = Shade(light: 0x8839EF, dark: 0xCBA6F7)
            theme.moneyInShade = Shade(light: 0x1E66F5, dark: 0x89B4FA)
            theme.moneyOutShade = Shade(light: 0xFE640B, dark: 0xFAB387)
        case .solarized:
            theme.pageShade = Shade(light: 0xFDF6E3, dark: 0x002B36)
            theme.sidebarShade = Shade(light: 0xEEE8D5, dark: 0x01222B)
            theme.bannerShade = Shade(light: 0xEEE8D5, dark: 0x073642)
            theme.selectionShade = Shade(light: 0xE1EADF, dark: 0x0B4454)
            theme.lineShade = Shade(light: 0xD3CCB8, dark: 0x2A5560)
            theme.textShade = Shade(light: 0x073642, dark: 0xEEE8D5)
            theme.quietShade = Shade(light: 0x586E75, dark: 0x93A1A1)
            theme.accentShade = Shade(light: 0x2AA198, dark: 0x2AA198)
            theme.moneyInShade = Shade(light: 0x268BD2, dark: 0x268BD2)
            theme.moneyOutShade = Shade(light: 0xCB4B16, dark: 0xCB4B16)
        case .gruvbox:
            theme.pageShade = Shade(light: 0xFBF1C7, dark: 0x282828)
            theme.sidebarShade = Shade(light: 0xF2E5BC, dark: 0x1D2021)
            theme.bannerShade = Shade(light: 0xEBDBB2, dark: 0x3C3836)
            theme.selectionShade = Shade(light: 0xF0DCA2, dark: 0x4A4030)
            theme.lineShade = Shade(light: 0xD5C4A1, dark: 0x504945)
            theme.textShade = Shade(light: 0x3C3836, dark: 0xEBDBB2)
            theme.quietShade = Shade(light: 0x7C6F64, dark: 0xA89984)
            theme.accentShade = Shade(light: 0xB57614, dark: 0xFABD2F)
            theme.moneyInShade = Shade(light: 0x076678, dark: 0x83A598)
            theme.moneyOutShade = Shade(light: 0xAF3A03, dark: 0xFE8019)
        case .nord:
            theme.pageShade = Shade(light: 0xECEFF4, dark: 0x2E3440)
            theme.sidebarShade = Shade(light: 0xE5E9F0, dark: 0x272C36)
            theme.bannerShade = Shade(light: 0xD8DEE9, dark: 0x3B4252)
            theme.selectionShade = Shade(light: 0xD3E1EC, dark: 0x3C4C60)
            theme.lineShade = Shade(light: 0xC2CAD8, dark: 0x4C566A)
            theme.textShade = Shade(light: 0x2E3440, dark: 0xECEFF4)
            theme.quietShade = Shade(light: 0x4C566A, dark: 0xA9B3C6)
            theme.accentShade = Shade(light: 0x5E81AC, dark: 0x88C0D0)
            theme.moneyInShade = Shade(light: 0x5E81AC, dark: 0x81A1C1)
            theme.moneyOutShade = Shade(light: 0xD08770, dark: 0xD08770)
        case .rosePine:
            theme.pageShade = Shade(light: 0xFAF4ED, dark: 0x191724)
            theme.sidebarShade = Shade(light: 0xF2E9E1, dark: 0x1F1D2E)
            theme.bannerShade = Shade(light: 0xEFE5DC, dark: 0x26233A)
            theme.selectionShade = Shade(light: 0xF0E0DF, dark: 0x332E48)
            theme.lineShade = Shade(light: 0xD5CDCB, dark: 0x403D52)
            theme.textShade = Shade(light: 0x575279, dark: 0xE0DEF4)
            theme.quietShade = Shade(light: 0x797593, dark: 0x908CAA)
            theme.accentShade = Shade(light: 0x907AA9, dark: 0xC4A7E7)
            theme.moneyInShade = Shade(light: 0x286983, dark: 0x9CCFD8)
            theme.moneyOutShade = Shade(light: 0xEA9D34, dark: 0xF6C177)
        case .tokyoNight:
            theme.pageShade = Shade(light: 0xE1E2E7, dark: 0x1A1B26)
            theme.sidebarShade = Shade(light: 0xD5D8E1, dark: 0x16161E)
            theme.bannerShade = Shade(light: 0xCFD3DF, dark: 0x24283B)
            theme.selectionShade = Shade(light: 0xCBD5EE, dark: 0x283457)
            theme.lineShade = Shade(light: 0xB4B9CC, dark: 0x3B4261)
            theme.textShade = Shade(light: 0x343B58, dark: 0xC0CAF5)
            theme.quietShade = Shade(light: 0x565A6E, dark: 0x787C99)
            theme.accentShade = Shade(light: 0x9854F1, dark: 0xBB9AF7)
            theme.moneyInShade = Shade(light: 0x2E7DE9, dark: 0x7AA2F7)
            theme.moneyOutShade = Shade(light: 0xB15C00, dark: 0xFF9E64)
        case .highContrast:
            theme.pageShade = Shade(light: 0xFFFFFF, dark: 0x000000)
            theme.sidebarShade = Shade(light: 0xF2F2F2, dark: 0x0F0F0F)
            theme.bannerShade = Shade(light: 0xE6E6E6, dark: 0x2B2B2B)
            theme.selectionShade = Shade(light: 0xCFE0FF, dark: 0x1F3A66)
            theme.lineShade = Shade(light: 0x6A6A6A, dark: 0xA0A0A0)
            theme.textShade = Shade(light: 0x000000, dark: 0xFFFFFF)
            theme.quietShade = Shade(light: 0x333333, dark: 0xDDDDDD)
            theme.accentShade = Shade(light: 0x0033B3, dark: 0x9CC8FF)
            theme.moneyInShade = Shade(light: 0x0033B3, dark: 0x9CC8FF)
            theme.moneyOutShade = Shade(light: 0x8A2E00, dark: 0xFFB266)
        }
        return theme.madeReadable()
    }
}

/// Gives everything inside it the theme chosen in Settings.
private struct ChosenTheme: ViewModifier {
    @AppStorage(ThemePick.settingName) private var pick = ThemePick.ready(.grey)
    @AppStorage(OwnThemes.settingName) private var own = OwnThemes()
    @AppStorage(ThemeMode.settingName) private var mode = ThemeMode.match
    @AppStorage(TextSize.settingName) private var size = TextSize.standard

    func body(content: Content) -> some View {
        content
            .environment(\.theme, own.theme(pick, size))
            .onChange(of: mode, initial: true) { mode.apply() }
    }
}

/// A grouped form on the theme's page instead of the Mac's grey.
private struct ThemedForm: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .font(theme.body)
            .foregroundStyle(theme.text)
            .background(theme.page)
    }
}

extension View {
    func chosenTheme() -> some View { modifier(ChosenTheme()) }
    func themedForm() -> some View { modifier(ThemedForm()) }
}

/// Every theme as a small sample of itself, your own after the ready-made ones.
struct ThemePicker: View {
    @Environment(\.theme) private var theme
    @ObservedObject var editor: ThemeEditor
    let size: TextSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Theme")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: theme.scaled(170)), spacing: 12)], spacing: 12) {
                ForEach(ThemeChoice.allCases) { sample($0.name, .ready($0)) }
                ForEach(editor.own.all) { sample($0.name, .own($0.id)) }
            }
            HStack {
                TextButton(editor.current == nil ? "Customize…" : "Edit…") { editor.edit() }.disabled(editor.isOpen)
                TextButton("Open Theme File…") { editor.chooseFile() }
            }
            if let problem = editor.fileProblem { Text(problem).foregroundStyle(theme.moneyOut) }
        }
    }

    private func sample(_ name: String, _ pick: ThemePick) -> some View {
        Button { editor.choose(pick) } label: {
            ThemeSample(name: name, isChosen: pick == editor.pick).environment(\.theme, editor.own.theme(pick, size))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(pick == editor.pick ? .isSelected : [])
    }
}

private struct ThemeSample: View {
    @Environment(\.theme) private var theme
    let name: String
    let isChosen: Bool

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(theme.sidebar).frame(width: 18)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(name).font(theme.body).foregroundStyle(theme.text).lineLimit(1)
                    Spacer(minLength: 0)
                    if isChosen { Image(systemName: "checkmark").font(theme.body).foregroundStyle(theme.accent) }
                }
                HStack(spacing: 8) {
                    Text("$50.00").font(theme.ledger).foregroundStyle(theme.moneyIn)
                    Text("$20.00").font(theme.ledger).foregroundStyle(theme.moneyOut)
                }
                .lineLimit(1)
                CategoryDots(colors: [.sky, .moss, .rose])
            }
            .padding(10)
        }
        .background(theme.page)
        .clipShape(.rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(isChosen ? theme.accent : theme.line) }
        .contentShape(.rect)
    }
}
