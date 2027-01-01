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
    var pageShade = Shade(light: 0xFFFFFF, dark: 0x1E1E1E)
    var selectionShade = Shade(light: 0xE6EDF6, dark: 0x2A3646)
    var lineShade = Shade(light: 0xC9CCD1, dark: 0x4B4F55)

    // MARK: What screens use

    var navigation: Font { font(navigationFace, baseSize) }
    var title: Font { font(headerFace, baseSize + 9).weight(.semibold) }
    var body: Font { font(headerFace, baseSize) }
    var ledger: Font { font(ledgerFace, baseSize).weight(.light) }
    var ledgerTotal: Font { font(ledgerFace, baseSize + 5).weight(.regular) }

    var text: Color { color(textShade) }
    var quiet: Color { color(quietShade) }
    var accent: Color { color(accentShade) }
    var moneyIn: Color { color(moneyInShade) }
    var moneyOut: Color { color(moneyOutShade) }
    var banner: Color { color(bannerShade) }
    var page: Color { color(pageShade) }
    var selection: Color { color(selectionShade) }
    var line: Color { color(lineShade) }

    /// The ledger and body fonts and the text color again, for the parts that are Mac views, such as text boxes and dropdowns.
    var ledgerField: NSFont { field(ledgerFace, "Light", .light) }
    var bodyField: NSFont { field(headerFace, "Regular", .regular) }
    /// The width of a ledger text box that fits this many characters.
    func ledgerWidth(_ characters: Int) -> CGFloat {
        let text = String(repeating: "0", count: characters) as NSString
        return max(60, text.size(withAttributes: [.font: ledgerField]).width.rounded(.up) + 14)
    }
    var fieldText: NSColor { nsColor(textShade) }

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

    private func field(_ face: Typeface, _ weightName: String, _ weight: NSFont.Weight) -> NSFont {
        // By name, because asking macOS for a light weight can pick an even thinner one.
        if case .named(let family) = face, Self.isInstalled(family),
           let font = NSFont(descriptor: NSFontDescriptor(fontAttributes: [.family: family, .face: weightName]), size: baseSize) { return font }
        return .monospacedSystemFont(ofSize: baseSize, weight: weight)
    }

    private func color(_ shade: Shade) -> Color { Color(nsColor: nsColor(shade)) }

    private func nsColor(_ shade: Shade) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? shade.dark : shade.light
            func part(_ shift: UInt32) -> CGFloat { CGFloat(hex >> shift & 0xFF) / 255 }
            return NSColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
        }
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
