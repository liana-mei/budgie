import AppKit
import SwiftUI

/// Every font and color in the app. Screens can't set their own, and tools/test_project.py checks that.
struct Theme: Sendable {
    enum Typeface: Hashable, Sendable {
        case sans, serif
        /// A font installed on this Mac, by family name. If it's missing, macOS's own monospaced font stands in.
        case named(String)
    }

    static func isInstalled(_ family: String) -> Bool {
        NSFontManager.shared.availableMembers(ofFontFamily: family)?.isEmpty == false
    }

    /// One color for light mode and one for dark, written like 0x1F5FA8.
    struct Shade: Hashable, Sendable {
        let light: UInt32
        let dark: UInt32
    }

    var baseSize: CGFloat = 13
    var navigationFace = Typeface.named("Azeret Mono")
    var headerFace = Typeface.named("Azeret Mono")
    /// Its digits must be equally wide, so columns line up.
    var ledgerFace = Typeface.named("Azeret Mono")

    var textShade = Shade(light: 0x26282B, dark: 0xE6E7E9)
    var quietShade = Shade(light: 0x62666C, dark: 0xA3A7AD)
    var accentShade = Shade(light: 0x1F5FA8, dark: 0x7DB3F0)
    var moneyInShade = Shade(light: 0x1F5FA8, dark: 0x7DB3F0)
    var moneyOutShade = Shade(light: 0xA84B08, dark: 0xF0A35E)
    var bannerShade = Shade(light: 0xE9EAEC, dark: 0x35383C)

    // MARK: What screens use

    var navigation: Font { font(navigationFace, baseSize) }
    var navigationHeading: Font { font(navigationFace, baseSize - 1).weight(.semibold) }
    var title: Font { font(headerFace, baseSize + 9).weight(.semibold) }
    var body: Font { font(headerFace, baseSize) }
    var ledger: Font { font(ledgerFace, baseSize) }
    var ledgerTotal: Font { font(ledgerFace, baseSize + 5).weight(.bold) }

    var text: Color { color(textShade) }
    var quiet: Color { color(quietShade) }
    var accent: Color { color(accentShade) }
    var moneyIn: Color { color(moneyInShade) }
    var moneyOut: Color { color(moneyOutShade) }
    var banner: Color { color(bannerShade) }

    /// For a balance, where only owing money stands out.
    func balance(_ isNegative: Bool) -> Color { isNegative ? moneyOut : text }

    /// Blue for money in, orange for money out, and plain for nothing.
    func money(_ cents: Int) -> Color { cents == 0 ? text : cents < 0 ? moneyOut : moneyIn }

    private func font(_ face: Typeface, _ size: CGFloat) -> Font {
        switch face {
        case .sans: .system(size: size)
        case .serif: .system(size: size, design: .serif)
        case .named(let name): Self.isInstalled(name) ? .custom(name, size: size) : .system(size: size, design: .monospaced)
        }
    }

    private func color(_ shade: Shade) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? shade.dark : shade.light
            func part(_ shift: UInt32) -> CGFloat { CGFloat(hex >> shift & 0xFF) / 255 }
            return NSColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
        })
    }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme()
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}
