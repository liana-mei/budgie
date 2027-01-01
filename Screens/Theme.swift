import AppKit
import BudgieCore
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

        /// How far apart two colors are in brightness, from 1 to 21. Small text needs at least 4.5 to be easy to read.
        static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
            func brightness(_ hex: UInt32) -> Double {
                func part(_ shift: UInt32) -> Double {
                    let c = Double(hex >> shift & 0xFF) / 255
                    return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
                }
                return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
            }
            let (x, y) = (brightness(a), brightness(b))
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }

        /// What this color looks like when some of it covers another.
        func over(_ page: Shade, _ strength: Double) -> Shade {
            Shade(light: Self.mix(page.light, light, strength), dark: Self.mix(page.dark, dark, strength))
        }

        private static func mix(_ a: UInt32, _ b: UInt32, _ amount: Double) -> UInt32 {
            [UInt32(16), 8, 0].reduce(0) { sum, shift in
                let (from, to) = (Double(a >> shift & 0xFF), Double(b >> shift & 0xFF))
                return sum | UInt32((from + (to - from) * amount).rounded()) << shift
            }
        }

        /// The same color, made just dark or light enough to stand out from every one of these.
        func standingOut(from pages: [Shade], by least: Double) -> Shade {
            func adjusted(_ hex: UInt32, _ pages: [UInt32], toward end: UInt32) -> UInt32 {
                for step in 0...50 {
                    let new = Self.mix(hex, end, Double(step) / 50)
                    if pages.allSatisfy({ Self.contrast(new, $0) > least }) { return new }
                }
                return end
            }
            return Shade(light: adjusted(light, pages.map(\.light), toward: 0x000000), dark: adjusted(dark, pages.map(\.dark), toward: 0xFFFFFF))
        }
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
    var sidebarShade = Shade(light: 0xF3F4F5, dark: 0x26282B)
    var pageShade = Shade(light: 0xFFFFFF, dark: 0x1E1E1E)
    var selectionShade = Shade(light: 0xE6EDF6, dark: 0x2A3646)
    var lineShade = Shade(light: 0xC9CCD1, dark: 0x4B4F55)

    /// The dots and badges for categories. Each must stand out from the page and from a selected row.
    var categoryShades: [CategoryColor: Shade] = [
        .sky: Shade(light: 0x2E86C9, dark: 0x6CB8EE), .cobalt: Shade(light: 0x2F4FB5, dark: 0x8C9FF2), .lagoon: Shade(light: 0x0F857F, dark: 0x4FC4BC),
        .forest: Shade(light: 0x2C6E3F, dark: 0x6DB37F), .moss: Shade(light: 0x66801F, dark: 0xA9C25A), .gold: Shade(light: 0x957100, dark: 0xE3C04C),
        .amber: Shade(light: 0xB8651B, dark: 0xF0A35E), .brick: Shade(light: 0xB23A2E, dark: 0xEF8A7D), .rose: Shade(light: 0xC43D6E, dark: 0xF28DB0),
        .plum: Shade(light: 0x8B3A86, dark: 0xD78AD2), .violet: Shade(light: 0x6B4BC0, dark: 0xB39DF3), .cocoa: Shade(light: 0x755238, dark: 0xC7A285),
    ]

    /// How much of a category's color its badge has.
    var badgeStrength = 0.24

    /// The same theme with any color that is too faint to read made stronger.
    func madeReadable() -> Theme {
        var new = self
        let pages = [pageShade, sidebarShade, bannerShade, selectionShade]
        new.textShade = textShade.standingOut(from: pages, by: 7)
        for color in [\Theme.quietShade, \.accentShade, \.moneyInShade, \.moneyOutShade] {
            new[keyPath: color] = self[keyPath: color].standingOut(from: pages, by: 4.6)
        }
        new.categoryShades = categoryShades.mapValues { $0.standingOut(from: [pageShade, selectionShade], by: 3.1) }
        // Names have to be readable on badges too, even ones in your own black or white. Paler badges come first, then stronger text.
        let colors = new.categoryShades.values + [0x000000, 0xFFFFFF].map { Shade(light: $0, dark: $0) }
        func badges(_ strength: Double) -> [Shade] { [pageShade, selectionShade].flatMap { page in colors.map { $0.over(page, strength) } } }
        let strengths = stride(from: badgeStrength, through: 0.16, by: -0.02)
        new.badgeStrength = strengths.first { new.textShade.standingOut(from: badges($0), by: 4.55) == new.textShade } ?? 0.16
        new.textShade = new.textShade.standingOut(from: badges(new.badgeStrength), by: 4.55)
        return new
    }

    /// A length that grows and shrinks with the text.
    func scaled(_ length: CGFloat) -> CGFloat { (length * scale).rounded() }
    var scale: CGFloat { baseSize / 13 }
    var panelWidth: CGFloat { scaled(310) }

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
    /// For something that only catches the pointer.
    var clear: Color { .clear }
    var sidebar: Color { color(sidebarShade) }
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
    /// The width an amount with this many characters takes in the ledger font.
    func amountWidth(_ characters: Int) -> CGFloat {
        (String(repeating: "0", count: characters) as NSString).size(withAttributes: [.font: ledgerField]).width.rounded(.up) + 2
    }
    var fieldText: NSColor { nsColor(textShade) }

    /// For a balance, where only owing money stands out.
    func balance(_ isNegative: Bool) -> Color { isNegative ? moneyOut : text }

    /// Your own colors look the same in light and dark mode.
    func category(_ name: CategoryColor) -> Color {
        color(name.hex.map { Shade(light: $0, dark: $0) } ?? categoryShades[name] ?? quietShade)
    }

    /// Behind a category's name. Pale enough to read the name on it, and grey without a color.
    func badge(_ name: CategoryColor?) -> Color { name.map { category($0).opacity(badgeStrength) } ?? banner }

    /// Blue for money in, orange for money out, and plain for nothing.
    func money(_ cents: Int) -> Color { cents == 0 ? text : cents < 0 ? moneyOut : moneyIn }

    /// A pending amount is quiet, because it isn't in the balance yet.
    func amount(_ row: RegisterRow) -> Color { row.isPending ? quiet : money(row.amount.cents) }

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

extension View {
    /// For something picked up off the page.
    func raised() -> some View { compositingGroup().shadow(color: Color.black.opacity(0.3), radius: 5, y: 3) }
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
